# 无主货仓：开箱游戏服务器
# 启动：/usr/bin/ruby -Eutf-8:utf-8 server.rb
# 可选环境变量：PORT（默认 8140）、HOST（默认 0.0.0.0，只给自己玩就设成 127.0.0.1）、DATA（存档文件）
require 'webrick'
require 'socket'
require_relative 'game'
require_relative 'ws'

$stdout.sync = true
PORT = Integer(ENV.fetch('PORT', '8140'))
HOST = ENV.fetch('HOST', '0.0.0.0')
GAME = Game.new(ENV.fetch('DATA', File.join(__dir__, 'data', 'save.json')))
ARENA = Battle::Arena.new(GAME)
PAGES = {
  '/' => ['index.html', 'text/html'], '/index.html' => ['index.html', 'text/html'], '/battle.js' => ['battle.js', 'text/javascript']
}.freeze
BODY_MAX = 32 * 1024

class Api < WEBrick::HTTPServlet::AbstractServlet
  def do_GET(req, res)
    token = req['X-Token']
    answer(res) do
      case req.path
      when '/api/catalog' then Catalog.public_view.merge(battle: Battle.public_view)
      when '/api/me'      then GAME.me(token)
      when '/api/world'   then GAME.world(token).merge(rooms: ARENA.counts)
      else raise Game::Oops.new('没有这个接口', 404)
      end
    end
  end

  def do_POST(req, res)
    answer(res) do
      raise Game::Oops.new('只接受 JSON', 415) unless req.content_type.to_s.start_with?('application/json')
      raise Game::Oops.new('请求缺少长度', 411) unless req['Content-Length']
      raise Game::Oops.new('请求太大', 413) if req.content_length > BODY_MAX
      body = JSON.parse(req.body.to_s.dup.force_encoding('UTF-8'))
      raise Game::Oops, '请求格式不对' unless body.is_a?(Hash)
      token = req['X-Token']
      case req.path
      when '/api/register' then GAME.register(body['name'])
      when '/api/open'     then GAME.open(token, body['case'], body['count'])
      when '/api/sell'     then GAME.sell(token, body['ids'])
      when '/api/craft'    then GAME.craft(token, body['ids'])
      when '/api/lock'     then GAME.keep(token, body['id'], body['on'])
      when '/api/equip'    then GAME.equip(token, body['slot'], body['id'])
      when '/api/claim'    then GAME.claim(token)
      else raise Game::Oops.new('没有这个接口', 404)
      end
    end
  end

  private

  def answer(res)
    res['Content-Type'] = 'application/json; charset=utf-8'
    res['Cache-Control'] = 'no-store'
    res.body = JSON.generate(yield)
  rescue Game::Oops => e
    res.status = e.status
    res.body = JSON.generate(error: e.message)
  rescue JSON::ParserError
    res.status = 400
    res.body = JSON.generate(error: '请求格式不对')
  rescue WEBrick::HTTPStatus::Status
    raise
  rescue StandardError => e
    warn "#{e.class}: #{e.message}\n  #{e.backtrace.first(5).join("\n  ")}"
    res.status = 500
    res.body = JSON.generate(error: '服务器出错了')
  end
end

# 对战走 WebSocket，和网页共用一个端口
class BattleLink < WEBrick::HTTPServlet::AbstractServlet
  def do_GET(req, res)
    key = req['Sec-WebSocket-Key']
    unless key && req['Upgrade'].to_s.casecmp?('websocket')
      res.status = 426
      res.body = 'WebSocket only'
      return
    end
    # 从这里起连接归对战使用，不再让 WEBrick 往里写普通回应
    res.keep_alive = false
    res.define_singleton_method(:send_response) { |_sock| nil }
    ws = Ws.new(req.instance_variable_get(:@socket), key)
    begin
      play(ws)
    ensure
      ws.close
    end
  end

  private

  def play(ws)
    hello = ws.pull(5)
    return unless hello.is_a?(String)
    hello = JSON.parse(hello)
    return unless hello.is_a?(Hash)
    token = hello['token'].to_s
    room, me = ARENA.join(hello['map'], GAME.fighter(token), ws.method(:push))
    begin
      while @server.status == :Running && (text = ws.pull)
        next if text == :idle
        msg = JSON.parse(text)
        next unless msg.is_a?(Hash)
        case msg['t']
        when 'i' then ARENA.input(room, me, msg)
        when 'g' then ARENA.regear(me, GAME.fighter(token)[:gear])
        end
      end
    ensure
      ARENA.leave(room, me)
    end
  rescue JSON::ParserError
    nil
  rescue Game::Oops, Battle::Arena::Full, ArgumentError => e
    ws.push(JSON.generate(t: 'x', error: e.message))
  end
end

begin
  server = WEBrick::HTTPServer.new(
    Port: PORT, BindAddress: HOST, AccessLog: [], DoNotReverseLookup: true, MaxClients: 100, RequestTimeout: 15,
    ServerSoftware: 'unbox', ServerName: 'localhost', # 不写名字的话，WEBrick 启动时会查本机名，可能卡 5 秒
    Logger: WEBrick::Log.new($stderr, WEBrick::Log::WARN)
  )
rescue Errno::EADDRINUSE
  abort "端口 #{PORT} 已被占用。服务器可能已经在运行，直接打开 http://localhost:#{PORT} 看看。"
end

server.mount('/api', Api)
server.mount('/ws', BattleLink)
server.mount_proc('/') do |req, res|
  file, type = PAGES[req.path]
  raise WEBrick::HTTPStatus::NotFound unless file
  res['Content-Type'] = type + '; charset=utf-8'
  res['Cache-Control'] = 'no-cache'
  res['X-Content-Type-Options'] = 'nosniff'
  res.body = File.binread(File.join(__dir__, 'public', file))
end

%w[INT TERM].each { |s| trap(s) { server.shutdown } }

puts '无主货仓已开门'
puts "  本机：http://localhost:#{PORT}"
if HOST == '0.0.0.0'
  Socket.ip_address_list.select(&:ipv4_private?).each { |a| puts "  同一 Wi-Fi：http://#{a.ip_address}:#{PORT}" }
end
puts '  按 Ctrl+C 关闭'
server.start
ARENA.stop
