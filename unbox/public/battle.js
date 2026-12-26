'use strict';
// 对战：大厅、地图绘制、操作和联网。胜负和伤害都由服务器计算，这里只负责显示和发送操作。
// 依赖 index.html 里的 $、el、fmt、api、cat、items、me、token、art、tag、beep、toast 等。
const Battle = (() => {
  const SLOT_NAME = { weapon: '武器', armor: '护具', charm: '饰品' };
  const THEME = {
    dock: { floor: '#66736d', floor2: '#5f6b66', line: '#d9b24a', pit: '#1c5566', pit2: '#3b8294', slow: '#66736d', walls: ['#b4532f', '#2f6f8f', '#c1953a', '#54784a'], edge: '#1d1a16' },
    tomb: { floor: '#b99e72', floor2: '#ae9367', line: '#94794d', pit: '#2d241a', pit2: '#4a3b2a', slow: '#dcc18a', walls: ['#7d6a4c', '#86724f', '#746145'], edge: '#2a2116' },
    star: { floor: '#aeb8b7', floor2: '#a4afae', line: '#e2632b', pit: '#0e1330', pit2: '#8ea0ff', slow: '#aeb8b7', walls: ['#e6e8e3', '#d8dcd8', '#dfe3df'], edge: '#1d2228' }
  };
  // 物品图里武器朝向不一，画之前先转正
  const TILT = { sword: -Math.PI / 4, dagger: -Math.PI / 4, axe: -Math.PI / 2, hammer: -Math.PI / 2, staff: -Math.PI / 2, bow: 0 };
  const COLORS = ['#ff7a3c', '#4fb3ff', '#ffd166', '#7ddc84', '#e58bff', '#ff8f9d', '#5fe0d0', '#c9b28a'];
  const B = () => cat.battle;
  const mapOf = id => B().maps.find(m => m.id === id);
  let rooms = {}, G = null;

  /* ---------- 地图绘制 ---------- */
  function blocks(rows, ch) {
    const used = rows.map(r => [...r].map(c => c !== ch)), out = [];
    for (let y = 0; y < rows.length; y++) for (let x = 0; x < rows[0].length; x++) {
      if (used[y][x]) continue;
      let w = 1, h = 1;
      while (x + w < rows[0].length && !used[y][x + w] && w < 4) w++;
      while (y + h < rows.length && h < 4 && used[y + h].slice(x, x + w).every(u => !u)) h++;
      for (let j = 0; j < h; j++) for (let i = 0; i < w; i++) used[y + j][x + i] = true;
      out.push([x, y, w, h]);
    }
    return out;
  }
  function paintMap(map, scale) {
    const T = B().tile, rows = map.rows, W = rows[0].length, H = rows.length, th = THEME[map.id] || THEME.dock;
    const cv = document.createElement('canvas'); cv.width = W * T * scale; cv.height = H * T * scale;
    const g = cv.getContext('2d'); g.scale(scale, scale);
    let seed = 7; const rnd = () => (seed = seed * 16807 % 2147483647) / 2147483647;
    const at = (x, y) => (rows[y] || '')[x] || '#';
    for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
      g.fillStyle = (x >> 1) + (y >> 1) & 1 ? th.floor : th.floor2; g.fillRect(x * T, y * T, T + .5, T + .5);
      if (rnd() < .25) { g.fillStyle = '#00000014'; g.fillRect(x * T + rnd() * 30, y * T + rnd() * 30, 4 + rnd() * 16, 3 + rnd() * 5) }
    }
    if (map.id === 'dock') { g.strokeStyle = th.line; g.lineWidth = 4; g.globalAlpha = .55; g.setLineDash([26, 18]); g.beginPath(); g.moveTo(W * T / 2, 4 * T); g.lineTo(W * T / 2, 20 * T); g.moveTo(T, 13.5 * T); g.lineTo((W - 1) * T, 13.5 * T); g.stroke(); g.setLineDash([]); g.globalAlpha = 1 }
    if (map.id === 'star') { g.strokeStyle = '#00000022'; g.lineWidth = 2; for (let x = 0; x < W; x += 2) for (let y = 0; y < H; y += 2) g.strokeRect(x * T + 3, y * T + 3, T * 2 - 6, T * 2 - 6) }
    for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
      const c = at(x, y), X = x * T, Y = y * T;
      if (c === '=') {
        g.fillStyle = th.slow; g.fillRect(X, Y, T + .5, T + .5); g.strokeStyle = '#b5975e'; g.lineWidth = 2.5;
        for (let i = 0; i < 3; i++) { g.beginPath(); g.moveTo(X, Y + 10 + i * 15); g.quadraticCurveTo(X + T / 4, Y + 4 + i * 15, X + T / 2, Y + 10 + i * 15); g.quadraticCurveTo(X + T * .75, Y + 16 + i * 15, X + T, Y + 10 + i * 15); g.stroke() }
      }
      if (c === '~') {
        g.fillStyle = th.pit; g.fillRect(X, Y, T + .5, T + .5);
        if (map.id === 'dock') { g.strokeStyle = th.pit2; g.lineWidth = 3; g.lineCap = 'round'; for (let i = 0; i < 2; i++) { const a = X + 6 + rnd() * 18, b = Y + 14 + i * 20; g.beginPath(); g.moveTo(a, b); g.lineTo(a + 14, b); g.stroke() } }
        else for (let i = 0; i < 4; i++) { g.fillStyle = th.pit2; g.globalAlpha = .3 + rnd() * .6; g.fillRect(X + rnd() * T, Y + rnd() * T, 2.5, 2.5); g.globalAlpha = 1 }
        g.fillStyle = '#0006'; if (at(x, y - 1) !== '~') g.fillRect(X, Y, T + .5, 12);
        g.strokeStyle = th.edge; g.lineWidth = 4; g.beginPath();
        if (at(x, y - 1) !== '~') { g.moveTo(X, Y); g.lineTo(X + T, Y) } if (at(x, y + 1) !== '~') { g.moveTo(X, Y + T); g.lineTo(X + T, Y + T) }
        if (at(x - 1, y) !== '~') { g.moveTo(X, Y); g.lineTo(X, Y + T) } if (at(x + 1, y) !== '~') { g.moveTo(X + T, Y); g.lineTo(X + T, Y + T) }
        g.stroke();
      }
    }
    const walls = blocks(rows, '#');
    g.fillStyle = '#0004'; for (const [x, y, w, h] of walls) g.fillRect(x * T + 8, y * T + 10, w * T, h * T);
    walls.forEach(([x, y, w, h], i) => {
      const X = x * T, Y = y * T, WW = w * T, HH = h * T, F = 17, rim = x === 0 || y === 0 || x + w === W || y + h === H;
      const c = rim ? th.walls[th.walls.length - 1] : th.walls[i % th.walls.length];
      g.fillStyle = c; g.fillRect(X, Y, WW, HH);
      if (rim) { g.fillStyle = '#0005'; g.fillRect(X, Y, WW, HH) }
      if (map.id === 'dock') { g.fillStyle = '#0000002b'; if (WW >= HH) for (let k = 6; k < WW - 4; k += 12) g.fillRect(X + k, Y, 5, HH - F); else for (let k = 6; k < HH - F - 4; k += 12) g.fillRect(X, Y + k, WW, 5) }
      if (map.id === 'tomb') { g.strokeStyle = '#00000038'; g.lineWidth = 3; g.strokeRect(X + 9, Y + 9, WW - 18, HH - F - 16); g.fillStyle = '#ffffff1c'; g.fillRect(X, Y, WW, 5) }
      if (map.id === 'star') { g.fillStyle = th.line; g.fillRect(X, Y + HH - F - 7, WW, 5); g.fillStyle = '#00000018'; for (let k = T; k < WW; k += T) g.fillRect(X + k - 1, Y, 3, HH - F) }
      g.fillStyle = '#00000066'; g.fillRect(X, Y + HH - F, WW, F);
      g.strokeStyle = th.edge; g.lineWidth = 3.5; g.strokeRect(X + 1.5, Y + 1.5, WW - 3, HH - 3);
      g.beginPath(); g.moveTo(X, Y + HH - F); g.lineTo(X + WW, Y + HH - F); g.lineWidth = 2.5; g.stroke();
    });
    return cv;
  }

  /* ---------- 大厅 ---------- */
  const worn = id => !!me && Object.values(me.gear).includes(id);
  function lobby() {
    if (!me) return;
    $('gear').replaceChildren(...Object.entries(SLOT_NAME).map(([slot, name]) => {
      const i = me.items.find(i => i.id === me.gear[slot]), box = el('div', 'slot');
      const b = i ? tag(items[i.d], B().gear[i.d].text, i.s, 'button') : el('button', 'tag empty');
      if (!i) b.append(el('b', '', `选${name}`), el('small', '', slot === 'weapon' ? '现在用木棍' : '现在没有'));
      b.classList.add('pick'); b.setAttribute('aria-label', `${name}：${i ? items[i.d].name : '未装备'}`); b.onclick = () => choose(slot);
      box.append(el('p', '', name), b); return box;
    }));
    if (!$('maps').children.length) $('maps').replaceChildren(...B().maps.map(m => {
      const c = el('article', 'map paper'), t = el('div'), b = el('button', 'btn', '进入地图'), pic = paintMap(m, .3);
      pic.setAttribute('role', 'img'); pic.setAttribute('aria-label', `${m.name}的俯视图`);
      const who = el('p', 'in'); who.dataset.room = m.id;
      t.append(el('h3', '', m.name), el('p', '', m.note), who, b); b.onclick = () => enter(m.id); c.append(pic, t); return c;
    }));
    crowd();
  }
  function crowd(r) {
    if (r) rooms = r;
    for (const p of document.querySelectorAll('#maps [data-room]')) { const n = rooms[p.dataset.room] || 0; p.textContent = n ? `${n} 位玩家正在里面` : '现在只有机器人' }
  }
  function choose(slot) {
    const list = me.items.filter(i => B().gear[i.d].slot === slot).sort((a, b) => items[b.d].rarity - items[a.d].rarity || b.v - a.v);
    $('gearT').textContent = `选${SLOT_NAME[slot]}`;
    $('gearP').textContent = list.length ? '装备上场不会丢失，也不会磨损。' : `背包里还没有${SLOT_NAME[slot]}，先去开几箱吧。没有装备也能上场。`;
    $('gearL').replaceChildren(...list.map(i => {
      const b = tag(items[i.d], B().gear[i.d].text, i.s, 'button'); b.classList.add('pick'); b.classList.toggle('on', me.gear[slot] === i.id);
      b.onclick = () => equip(slot, i.id); return b;
    }));
    $('gearN').hidden = !me.gear[slot]; $('gearN').onclick = () => equip(slot, null);
    $('gearD').showModal();
  }
  async function equip(slot, id) {
    try {
      const r = await api('equip', { slot, id }); $('gearD').close(); setMe(r.me); beep(id ? 520 : 300, .1, .06, 'triangle');
      if (G) { G.send({ t: 'g' }); toast('下次复活时换上新装备') }
    } catch (e) { fail(e) }
  }

  /* ---------- 联网 ---------- */
  const keys = new Set();
  function enter(id) {
    if (G || busy || !me) return;
    const map = mapOf(id), dpr = Math.min(devicePixelRatio || 1, 2);
    G = {
      map, art: paintMap(map, Math.min(dpr, 1.5)), id: null, roster: new Map(), snaps: [], fx: [], nums: [], sway: new Map(), packs: map.rows.join('').replace(/[^+]/g, '').split('').map(() => 1),
      crate: null, left: B().round, aim: 0, fire: false, dash: false, pos: null, cam: null, mouse: null, sticks: {}, shake: 0, last: performance.now(), images: new Map(), spots: [], earned: 0,
      send(m) { if (this.ws.readyState === 1) this.ws.send(JSON.stringify(m)) }
    };
    map.rows.forEach((r, y) => [...r].forEach((c, x) => { if (c === '+') G.spots.push([(x + .5) * B().tile, (y + .5) * B().tile]) }));
    const g = G, ws = g.ws = new WebSocket(`${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/ws`);
    ws.onopen = () => ws.send(JSON.stringify({ token, map: id }));
    ws.onmessage = e => { if (G === g) receive(JSON.parse(e.data)) };
    ws.onclose = () => { if (G === g) quit(g.error || '和对战服务器断开了') };
    $('field').hidden = false; $('fMap').textContent = map.name; $('fEnd').hidden = true; $('fDead').hidden = true; $('fKills').replaceChildren(); $('fTip').hidden = false;
    document.body.classList.add('fighting'); keys.clear(); size(); $('fLeave').focus({ preventScroll: true }); $('fLeave').blur();
    g.timer = setInterval(sendInput, 50); requestAnimationFrame(frame);
  }
  function quit(why) {
    if (!G) return; const g = G; G = null;
    clearInterval(g.timer); g.ws.close(); $('field').hidden = true; document.body.classList.remove('fighting');
    if (why) toast(why); else if (g.earned) toast(`这次对战赚了 ${fmt(g.earned)} 金币`);
    setTimeout(async () => { try { setMe((await api('me')).me); world() } catch {} }, 250);
  }
  function sendInput() {
    if (!G) return;
    const idle = document.hidden || $('gearD').open, m = idle ? [0, 0] : moveDir();
    G.send({ t: 'i', x: +m[0].toFixed(2), y: +m[1].toFixed(2), a: +G.aim.toFixed(3), f: G.fire && !idle ? 1 : 0, d: G.dash && !idle ? 1 : 0 });
    G.dash = false;
  }
  function moveDir() {
    const s = G.sticks.move; if (s) return [s.x, s.y];
    const k = (...a) => a.some(c => keys.has(c)) ? 1 : 0;
    const x = k('KeyD', 'ArrowRight') - k('KeyA', 'ArrowLeft'), y = k('KeyS', 'ArrowDown') - k('KeyW', 'ArrowUp'), l = Math.hypot(x, y) || 1;
    return [x / l, y / l];
  }
  function receive(m) {
    if (m.t === 'x') { G.error = m.error; return }
    if (m.t === 'w') { G.id = m.id; return }
    if (m.t === 'r') { G.roster = new Map(m.list.map(p => [p.id, p])); board(); return }
    if (m.t === 'e') { ending(m); return }
    m.at = performance.now(); G.snaps.push(m); if (G.snaps.length > 12) G.snaps.shift();
    if (m.left > 0 && !$('fEnd').hidden) $('fEnd').hidden = true;
    G.left = m.left; G.packs = m.k; G.crate = m.c;
    for (const e of m.e) event(e, m);
    const mine = m.p.find(p => p[0] === G.id); if (mine) hud(mine);
  }
  const nameOf = id => G.roster.get(id)?.name || '';
  function event([k, a, b, n, x, y], m) {
    const mine = a === G.id;
    if (k === 'a') { G.sway.set(a, performance.now()); if (mine) beep(230, .07, .04, 'triangle') }
    if (k === 'd' && mine) beep(420, .1, .04, 'sine');
    if (k === 'h') {
      G.nums.push({ x, y: y - 26, v: n, t: .7, c: mine ? '#ff5a4a' : b === G.id ? '#fff3d6' : '#ffffff88' });
      for (let i = 0; i < 6; i++) G.fx.push({ x, y, vx: (Math.random() - .5) * 320, vy: (Math.random() - .5) * 320, t: .3, l: .3, c: '#fff1c9', s: 5 });
      if (mine) { G.shake = 7; beep(110, .12, .09, 'sawtooth') } else if (b === G.id) beep(640, .05, .06, 'square');
    }
    if (k === 'b') { G.fx.push({ ring: 74, x: a, y: b, t: .3, l: .3, c: '#ffb36b' }); beep(90, .16, .05, 'sawtooth') }
    if (k === 'k') {
      const li = el('li', '', ''), w = el('b', '', nameOf(a)); if (mine) w.className = 'me';
      li.append(w, ' 击败了 ', el('b', b === G.id ? 'me' : '', nameOf(b))); $('fKills').append(li); setTimeout(() => li.remove(), 5000);
      while ($('fKills').children.length > 4) $('fKills').firstChild.remove();
      const p = m.p.find(p => p[0] === b); if (p) for (let i = 0; i < 22; i++) G.fx.push({ x: p[1], y: p[2], vx: (Math.random() - .5) * 560, vy: (Math.random() - .5) * 560, t: .6, l: .6, c: colorOf(b), s: 8 });
      if (mine) { beep(523, .1, .08, 'triangle'); beep(784, .2, .08, 'triangle', .09) }
    }
    if (k === 'p' && mine) { beep(700, .1, .07, 'sine'); beep(930, .14, .07, 'sine', .07) }
    if (k === 'c' && mine) { G.earned += b; const p = m.p.find(p => p[0] === a); if (p) G.nums.push({ x: p[1], y: p[2] - 44, v: `+${b} 金币`, t: 1.3, c: '#ffd166' }) }
  }

  /* ---------- 画面 ---------- */
  const colorOf = id => id === G.id ? '#ff7a3c' : COLORS[1 + id % (COLORS.length - 1)];
  function board() {
    const list = [...G.roster.values()].sort((a, b) => b.k - a.k || a.d - b.d);
    const n = innerWidth <= 640 ? 4 : 6, own = list.findIndex(p => p.id === G.id); if (own >= n) list.splice(n - 1, 0, list.splice(own, 1)[0]); // 自己排在后面也要看得到
    $('fBoard').replaceChildren(...list.slice(0, n).map(p => {
      const li = el('li', p.id === G.id ? 'me' : ''), dot = el('i'); dot.style.background = colorOf(p.id);
      li.append(dot, el('span', '', p.name), el('b', 'n', p.k)); return li;
    }));
  }
  function hud(p) {
    const r = G.roster.get(G.id), max = r?.max || 100, s = Math.ceil(G.left);
    $('fTime').textContent = `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`; $('fTime').classList.toggle('low', s <= 20);
    $('fHp').style.width = `${Math.min(100, p[4] / max * 100)}%`; $('fHpN').textContent = `${p[4]} / ${max}`;
    $('fDash').classList.toggle('off', p[6] > 0); $('fDash').textContent = p[6] > 0 ? `冲刺 ${p[6].toFixed(1)}` : '冲刺就绪';
    const dead = p[5] & 1; $('fDead').hidden = !dead || !$('fEnd').hidden; if (dead) $('fDeadN').textContent = `${Math.ceil(p[7])} 秒后重新上场`;
    $('fCoin').textContent = `本次 +${fmt(G.earned)}`;
  }
  function ending(m) {
    const mine = m.list.findIndex(p => p.id === G.id), P = B().prizes;
    $('fEndT').textContent = mine === 0 ? '你赢了这一局' : `你是第 ${mine + 1} 名`;
    const tb = el('tbody');
    m.list.forEach((p, i) => { const tr = el('tr', p.id === G.id ? 'me' : ''); tr.append(el('td', 'n', i + 1), el('td', '', p.name), el('td', 'n', p.k), el('td', 'n', p.d), el('td', 'n', p.bot ? '' : `+${p.coins}`)); tb.append(tr) });
    const t = el('table'), h = el('tr'); for (const x of ['名次', '名字', '击败', '倒下', '金币']) h.append(el('th', '', x)); const th = el('thead'); th.append(h); t.append(th, tb); $('fEndL').replaceChildren(t);
    $('fEndP').textContent = `前三名奖金 ${P.join('、')} 金币，至少击败一次才有。下一局 ${Math.ceil(m.next)} 秒后自动开始。`;
    $('fEnd').hidden = false; $('fDead').hidden = true; fanfare(mine === 0 ? 4 : 2);
  }
  function size() { const c = $('arena'), d = Math.min(devicePixelRatio || 1, 2); c.width = innerWidth * d; c.height = innerHeight * d }
  function picture(d) {
    if (!d) return null;
    if (!G.images.has(d.id)) {
      const im = new Image(); im.src = 'data:image/svg+xml,' + encodeURIComponent(art(d).replace('<svg ', '<svg xmlns="http://www.w3.org/2000/svg" width="136" height="136" ')); G.images.set(d.id, im);
    }
    const im = G.images.get(d.id); return im.complete && im.naturalWidth ? im : null;
  }
  const solid = (x, y) => { const T = B().tile, c = (G.map.rows[Math.floor(y / T)] || '')[Math.floor(x / T)] || '#'; return c };
  function blocked(x, y) {
    const T = B().tile, R = B().radius;
    for (let cy = Math.floor((y - R) / T); cy <= Math.floor((y + R) / T); cy++) for (let cx = Math.floor((x - R) / T); cx <= Math.floor((x + R) / T); cx++) {
      const c = (G.map.rows[cy] || '')[cx] || '#'; if (c !== '#' && c !== '~') continue;
      const nx = Math.max(cx * T, Math.min(x, (cx + 1) * T)), ny = Math.max(cy * T, Math.min(y, (cy + 1) * T));
      if ((x - nx) ** 2 + (y - ny) ** 2 < R * R) return true;
    }
    return false;
  }
  // 自己的位置先在本地走，再慢慢对齐服务器，这样按键没有延迟感
  function predict(dt, p, dead) {
    if (!G.pos || dead || Math.hypot(G.pos.x - p[1], G.pos.y - p[2]) > 110) { G.pos = { x: p[1], y: p[2] }; return }
    const m = moveDir(), v = (G.roster.get(G.id)?.speed || B().speed) * (solid(G.pos.x, G.pos.y) === '=' ? .6 : 1);
    if (!(p[5] & 4) && $('fEnd').hidden && !$('gearD').open) { const x = G.pos.x + m[0] * v * dt, y = G.pos.y + m[1] * v * dt; if (!blocked(x, G.pos.y)) G.pos.x = x; if (!blocked(G.pos.x, y)) G.pos.y = y }
    const pull = Math.min(1, dt * (p[5] & 4 ? 24 : m[0] || m[1] ? 5 : 12)); G.pos.x += (p[1] - G.pos.x) * pull; G.pos.y += (p[2] - G.pos.y) * pull;
  }
  function between(now) {
    const s = G.snaps, t = now - 90; let i = s.length - 1; while (i > 0 && s[i].at > t) i--;
    const a = s[i], b = s[i + 1] || a, f = b === a ? 0 : Math.min(1, Math.max(0, (t - a.at) / (b.at - a.at)));
    const mix = (A, B, ang) => A.map(p => {
      const q = B.find(o => o[0] === p[0]); if (!q || Math.hypot(q[1] - p[1], q[2] - p[2]) > 160) return q || p;
      const r = q.slice(); r[1] = p[1] + (q[1] - p[1]) * f; r[2] = p[2] + (q[2] - p[2]) * f;
      let d = q[3] - p[3]; d -= Math.round(d / (2 * Math.PI)) * 2 * Math.PI; r[3] = p[3] + d * f; return r;
    });
    return { p: mix(a.p, b.p), b: mix(a.b, b.b) };
  }
  function frame(now) {
    if (!G) return; requestAnimationFrame(frame);
    const dt = Math.min(.05, (now - G.last) / 1000); G.last = now;
    if (!G.snaps.length) return;
    const latest = G.snaps[G.snaps.length - 1], mine = latest.p.find(p => p[0] === G.id); if (!mine) return;
    const dead = mine[5] & 1; predict(dt, mine, dead);
    const c = $('arena'), g = c.getContext('2d'), T = B().tile, MW = G.map.rows[0].length * T, MH = G.map.rows.length * T;
    const z = Math.max(c.width / 1250, c.height / 740), vw = c.width / z, vh = c.height / z;
    const tx = MW < vw ? MW / 2 : Math.max(vw / 2, Math.min(MW - vw / 2, G.pos.x)), ty = MH < vh ? MH / 2 : Math.max(vh / 2, Math.min(MH - vh / 2, G.pos.y));
    G.cam ||= { x: tx, y: ty }; const e = Math.min(1, dt * 11); G.cam.x += (tx - G.cam.x) * e; G.cam.y += (ty - G.cam.y) * e;
    G.shake = Math.max(0, G.shake - dt * 30); const sh = calm.matches ? 0 : G.shake, ox = (Math.random() - .5) * sh, oy = (Math.random() - .5) * sh;
    if (G.mouse && !G.sticks.aim) { const d = c.width / innerWidth; G.aim = Math.atan2((G.mouse[1] * d - c.height / 2) / z + G.cam.y - G.pos.y, (G.mouse[0] * d - c.width / 2) / z + G.cam.x - G.pos.x) }
    g.setTransform(1, 0, 0, 1, 0, 0); g.fillStyle = '#071616'; g.fillRect(0, 0, c.width, c.height);
    g.setTransform(z, 0, 0, z, c.width / 2 - (G.cam.x + ox) * z, c.height / 2 - (G.cam.y + oy) * z);
    g.drawImage(G.art, 0, 0, MW, MH);
    G.spots.forEach(([x, y], i) => {
      g.fillStyle = '#0003'; g.beginPath(); g.arc(x, y, 21, 0, 7); g.fill();
      if (!G.packs[i]) return; const b = Math.sin(now / 300 + i) * 2;
      g.fillStyle = '#f7f2e6'; g.strokeStyle = '#1d1a16'; g.lineWidth = 3; g.fillRect(x - 15, y - 13 + b, 30, 26); g.strokeRect(x - 15, y - 13 + b, 30, 26);
      g.fillStyle = '#d0202e'; g.fillRect(x - 3.5, y - 9 + b, 7, 18); g.fillRect(x - 9, y - 3.5 + b, 18, 7);
    });
    if (G.crate) {
      const [x, y] = G.crate; g.strokeStyle = '#ffd166'; g.lineWidth = 3; g.globalAlpha = .5 + Math.sin(now / 200) * .4; g.beginPath(); g.arc(x, y, 32, 0, 7); g.stroke(); g.globalAlpha = 1;
      g.fillStyle = '#a8743c'; g.strokeStyle = '#1d1a16'; g.fillRect(x - 19, y - 16, 38, 32); g.strokeRect(x - 19, y - 16, 38, 32); g.fillStyle = '#ffd166'; g.fillRect(x - 5, y - 16, 10, 32);
    }
    const w = between(now);
    for (const p of w.p) if (!(p[5] & 1)) person(g, p[0] === G.id ? [p[0], G.pos.x, G.pos.y, G.aim, mine[4], mine[5]] : p, now);
    for (const [, x, y, a, kind] of w.b) {
      g.save(); g.translate(x, y); g.rotate(a);
      if (kind) { g.fillStyle = '#ffb36b66'; g.beginPath(); g.arc(0, 0, 15, 0, 7); g.fill(); g.fillStyle = '#fff3d6'; g.beginPath(); g.arc(0, 0, 8, 0, 7); g.fill() }
      else { g.strokeStyle = '#1d1a16'; g.lineWidth = 6; g.beginPath(); g.moveTo(-20, 0); g.lineTo(8, 0); g.stroke(); g.strokeStyle = '#fff3d6'; g.lineWidth = 3; g.stroke() }
      g.restore();
    }
    G.fx = G.fx.filter(f => (f.t -= dt) > 0);
    for (const f of G.fx) {
      const k = f.t / f.l; g.globalAlpha = k;
      if (f.ring) { g.strokeStyle = f.c; g.lineWidth = 8; g.beginPath(); g.arc(f.x, f.y, f.ring * (1 - k * .7), 0, 7); g.stroke() }
      else { f.x += f.vx * dt; f.y += f.vy * dt; g.fillStyle = f.c; g.fillRect(f.x - f.s / 2, f.y - f.s / 2, f.s, f.s) }
    }
    G.nums = G.nums.filter(n => (n.t -= dt) > 0); g.textAlign = 'center'; g.lineJoin = 'round';
    for (const n of G.nums) { n.y -= 42 * dt; g.globalAlpha = Math.min(1, n.t * 3); g.font = '700 21px "DIN Condensed","Avenir Next Condensed","PingFang SC",sans-serif'; g.strokeStyle = '#1d1a16'; g.lineWidth = 5; g.strokeText(n.v, n.x, n.y); g.fillStyle = n.c; g.fillText(n.v, n.x, n.y) }
    g.globalAlpha = 1;
    // 空投在屏幕外时，在边上指个方向
    if (G.crate && !dead) {
      const dx = G.crate[0] - G.cam.x, dy = G.crate[1] - G.cam.y, k = Math.max(Math.abs(dx) / (vw / 2 - 46), Math.abs(dy) / (vh / 2 - 46));
      if (k > 1) { g.save(); g.translate(G.cam.x + dx / k, G.cam.y + dy / k); g.rotate(Math.atan2(dy, dx)); g.fillStyle = '#ffd166'; g.strokeStyle = '#1d1a16'; g.lineWidth = 3; g.beginPath(); g.moveTo(16, 0); g.lineTo(-10, -13); g.lineTo(-10, 13); g.closePath(); g.stroke(); g.fill(); g.restore() }
    }
  }
  function person(g, [id, x, y, a, hp, bits], now) {
    const r = G.roster.get(id); if (!r) return;
    const R = B().radius, col = colorOf(id), W = B().weapons[r.kind], since = now - (G.sway.get(id) || -9999), wind = W.wind * 1000;
    g.fillStyle = '#0005'; g.beginPath(); g.ellipse(x + 2, y + R * .8, R * 1.05, R * .5, 0, 0, 7); g.fill();
    let turn = 0, push = 0;
    if (since < wind) { const k = since / wind; W.shot ? push = -5 * k : turn = -W.arc * k }
    else if (since < wind + 170) {
      const k = (since - wind) / 170;
      if (W.shot) push = -8 * (1 - k);
      else {
        turn = -W.arc + 2 * W.arc * Math.min(1, k * 1.6); if (k > .62) turn = W.arc * (1 - k) / .38;
        g.globalAlpha = .5 * (1 - k); g.fillStyle = '#fff3d6'; g.beginPath(); g.moveTo(x, y); g.arc(x, y, W.reach + 6, a - W.arc, a + W.arc); g.closePath(); g.fill(); g.globalAlpha = 1;
      }
    }
    if (bits & 2) { g.strokeStyle = '#fff'; g.globalAlpha = .45 + Math.sin(now / 90) * .3; g.lineWidth = 3; g.beginPath(); g.arc(x, y, R + 8, 0, 7); g.stroke(); g.globalAlpha = 1 }
    if (bits & 4) G.fx.push({ x: x + (Math.random() - .5) * 20, y: y + (Math.random() - .5) * 20, vx: 0, vy: 0, t: .25, l: .25, c: col, s: 14 });
    const hold = () => {
      g.save(); g.translate(x, y); g.rotate(a + turn);
      const d = items[r.gear.weapon], im = d && picture(d);
      if (im) { const L = r.kind === 'dagger' ? 44 : r.kind === 'bow' ? 46 : 58; g.translate((r.kind === 'bow' ? 20 : r.kind === 'dagger' ? 28 : 36) + push, 0); g.rotate(-TILT[r.kind]); g.drawImage(im, -L / 2, -L / 2, L, L) }
      else { g.fillStyle = '#8a6238'; g.strokeStyle = '#1d1a16'; g.lineWidth = 2.5; g.fillRect(12, -4, 38, 8); g.strokeRect(12, -4, 38, 8) }
      g.restore();
    };
    const behind = Math.sin(a) < 0; if (behind) hold();
    g.fillStyle = col; g.strokeStyle = '#1d1a16'; g.lineWidth = 3; g.beginPath(); g.arc(x, y, R, 0, 7); g.fill(); g.stroke();
    if (!(behind && Math.abs(Math.cos(a)) < .5)) { const ex = Math.cos(a) * 6, ey = Math.sin(a) * 5 - 1; g.fillStyle = r.bot ? '#ffd166' : '#fff'; g.strokeStyle = '#1d1a16'; g.lineWidth = 1.5; for (const s of [-6, 6]) { g.beginPath(); r.bot ? g.rect(x + s + ex - 3.5, y + ey - 3, 7, 6) : g.arc(x + s + ex, y + ey, 4.4, 0, 7); g.fill(); g.stroke(); g.fillStyle = '#1d1a16'; g.fillRect(x + s + ex * 1.25 - 1.4, y + ey - 1.4, 2.8, 2.8); g.fillStyle = r.bot ? '#ffd166' : '#fff' } }
    const ar = items[r.gear.armor], ai = ar && picture(ar);
    if (ai) { if (ar.shape === 'helm') g.drawImage(ai, x - 16, y - 39, 32, 32); else g.drawImage(ai, x + Math.cos(a) * 13 - 14 - Math.sin(a) * 13, y + Math.sin(a) * 13 - 14 + Math.cos(a) * 13, 28, 28) }
    if (!behind) hold();
    const top = y - (ai && ar.shape === 'helm' ? 48 : 34), k = Math.max(0, Math.min(1, hp / r.max));
    g.fillStyle = '#1d1a16'; g.fillRect(x - 23, top, 46, 7); g.fillStyle = id === G.id ? '#7ddc84' : '#ff6a5a'; g.fillRect(x - 21.5, top + 1.5, 43 * k, 4);
    g.font = '600 13px "PingFang SC",sans-serif'; g.textAlign = 'center'; g.lineWidth = 3.5; g.strokeStyle = '#1d1a16'; g.strokeText(r.name, x, top - 5); g.fillStyle = id === G.id ? '#ffd166' : '#fff'; g.fillText(r.name, x, top - 5);
  }

  /* ---------- 操作 ---------- */
  function init() {
    const c = $('arena'), typing = () => $('gearD').open;
    const GAME_KEYS = ['KeyW', 'KeyA', 'KeyS', 'KeyD', 'ArrowUp', 'ArrowDown', 'ArrowLeft', 'ArrowRight', 'Space'];
    addEventListener('keydown', e => {
      if (!G || typing()) return;
      if (e.code === 'Escape') { quit(); return }
      if (!GAME_KEYS.includes(e.code) || e.metaKey || e.ctrlKey) return; e.preventDefault();
      if (e.code === 'Space') { if (!e.repeat) G.dash = true } else keys.add(e.code);
      $('fTip').hidden = true;
    });
    addEventListener('keyup', e => keys.delete(e.code));
    addEventListener('blur', () => { keys.clear(); if (G) { G.fire = false; G.sticks = {} } });
    addEventListener('resize', () => { if (G) size() });
    c.addEventListener('contextmenu', e => e.preventDefault());
    c.addEventListener('pointerdown', e => {
      if (!G) return; e.preventDefault(); $('fTip').hidden = true; try { c.setPointerCapture(e.pointerId) } catch {}
      if (e.pointerType !== 'touch') { G.mouse = [e.clientX, e.clientY]; if (e.button === 0) G.fire = true; if (e.button === 2) G.dash = true; return }
      const k = e.clientX < innerWidth / 2 ? 'move' : 'aim'; G.mouse = null; $('field').classList.add('touch');
      if (!G.sticks[k]) { G.sticks[k] = { id: e.pointerId, ox: e.clientX, oy: e.clientY, x: 0, y: 0 }; knob(k) }
    });
    c.addEventListener('pointermove', e => {
      if (!G) return; if (e.pointerType !== 'touch') { G.mouse = [e.clientX, e.clientY]; return }
      for (const k of ['move', 'aim']) { const s = G.sticks[k]; if (s?.id !== e.pointerId) continue; const dx = e.clientX - s.ox, dy = e.clientY - s.oy, l = Math.max(52, Math.hypot(dx, dy)); s.x = dx / l; s.y = dy / l; if (k === 'aim' && Math.hypot(s.x, s.y) > .25) { G.aim = Math.atan2(s.y, s.x); G.fire = true } knob(k) }
    });
    const up = e => { if (!G) return; if (e.pointerType !== 'touch') { if (e.button === 0) G.fire = false; return } for (const k of ['move', 'aim']) if (G.sticks[k]?.id === e.pointerId) { delete G.sticks[k]; if (k === 'aim') G.fire = false; knob(k) } };
    c.addEventListener('pointerup', up); c.addEventListener('pointercancel', e => { if (G) G.fire = false; up(e) });
    const knob = k => { const s = G.sticks[k], n = $(k === 'move' ? 'sMove' : 'sAim'); n.hidden = !s; if (s) { n.style.left = s.ox + 'px'; n.style.top = s.oy + 'px'; n.firstChild.style.transform = `translate(${s.x * 42}px,${s.y * 42}px)` } };
    $('fDash').onpointerdown = e => { e.preventDefault(); if (G) G.dash = true };
    $('fLeave').onclick = () => quit(); $('fGear').onclick = () => { keys.clear(); G.fire = false; choose('weapon') };
    $('fEndX').onclick = () => quit();
  }
  return { init, lobby, crowd, worn, slotOf: d => B().gear[d]?.slot, equip };
})();
