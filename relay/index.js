import { DurableObject } from "cloudflare:workers";

// 只转发，不保存任何内容。
// 队员发来的消息只给房主；房主发来的消息给所有队员。以 ! 开头的是中转自己的控制消息。
const MAX_GUESTS = 5;
const MAX_LEN = 65536;
const MAX_PER_SEC = 80;
const isOpen = (ws) => ws.readyState === 1;

export class Room extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.rate = new WeakMap();
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair("ping", "pong"));
  }
  host() {
    return this.ctx.getWebSockets("host").find(isOpen);
  }
  guests() {
    return this.ctx.getWebSockets("guest").filter(isOpen);
  }

  async fetch(request) {
    const q = new URL(request.url).searchParams;
    const role = q.get("role") === "host" ? "host" : "guest";
    const id = q.get("i") || "";
    const key = q.get("k") || "";
    if (request.headers.get("Upgrade") !== "websocket") return new Response("需要 WebSocket", { status: 426 });
    if (!/^[a-z0-9]{1,16}$/.test(id) || !/^[a-z0-9]{8,40}$/.test(key)) return new Response("参数不对", { status: 400 });

    const [client, server] = Object.values(new WebSocketPair());
    const reply = () => new Response(null, { status: 101, webSocket: client });
    const refuse = (code, why) => {
      server.accept();
      server.close(code, why);
      return reply();
    };

    if (role === "host") {
      const old = this.host();
      if (old) {
        // 同一个房主断线重连，用新连接顶掉旧的
        if (old.deserializeAttachment()?.key !== key) return refuse(4009, "taken");
        old.close(4008, "replaced");
      }
    } else {
      if (!this.host()) return refuse(4404, "no room");
      const mine = this.guests().filter((w) => w.deserializeAttachment()?.id === id);
      if (mine.some((w) => w.deserializeAttachment().key !== key)) return refuse(4009, "taken");
      if (this.guests().length - mine.length >= MAX_GUESTS) return refuse(4003, "full");
      for (const w of mine) w.close(4008, "replaced");
    }
    this.ctx.acceptWebSocket(server, [role]);
    server.serializeAttachment({ role, id, key });
    server.send("!ok");
    return reply();
  }

  webSocketMessage(ws, msg) {
    if (typeof msg !== "string" || msg.length > MAX_LEN) return ws.close(1009, "too big");
    const now = Date.now();
    const r = this.rate.get(ws);
    if (!r || now - r.t > 1000) this.rate.set(ws, { t: now, n: 1 });
    else if (++r.n > MAX_PER_SEC) return ws.close(1008, "too fast");

    const { role } = ws.deserializeAttachment() ?? {};
    if (role === "host" && msg.startsWith("!kick:")) {
      const id = msg.slice(6);
      for (const g of this.guests()) if (g.deserializeAttachment()?.id === id) g.close(4003, "full");
      return;
    }
    if (msg[0] !== "{") return;
    if (role === "host") for (const g of this.guests()) this.push(g, msg);
    else this.push(this.host(), msg);
  }
  push(ws, msg) {
    try {
      ws?.send(msg);
    } catch {}
  }

  webSocketClose(ws, code) {
    this.gone(ws, code);
    try {
      ws.close();
    } catch {}
  }
  webSocketError(ws) {
    this.gone(ws, 1006);
  }
  gone(ws, code) {
    const { role, id } = ws.deserializeAttachment() ?? {};
    if (role === "guest") {
      // 如果只是换了条新连接，就不算离开
      if (!this.guests().some((g) => g !== ws && g.deserializeAttachment()?.id === id)) this.push(this.host(), "!bye:" + id);
    } else if (role === "host" && [1000, 1001, 4000].includes(code)) {
      // 房主主动离开才散场；意外断线时留着队员，等房主重连
      for (const g of this.guests()) g.close(4001, "host left");
    }
  }
}

export default {
  fetch: () => new Response("Not found", { status: 404 }),
};
