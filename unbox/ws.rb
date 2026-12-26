require 'digest'
require 'socket'

# 最小的 WebSocket 服务端，够对战用：只收短文本，单独一个线程负责发送。
class Ws
  GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11'.freeze
  MAX = 1024
  BACKLOG = 80 # 对方收不过来时，积压超过这么多条就断开

  def initialize(io, key)
    @io = io
    @queue = Queue.new
    io.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY, 1)
    io.write("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" \
             "Sec-WebSocket-Accept: #{Digest::SHA1.base64digest(key + GUID)}\r\n\r\n")
    @writer = Thread.new { pump }
  end

  # 传 nil 表示关闭
  def push(text)
    return if @closed
    if text.nil? || @queue.size > BACKLOG
      @closed = true
      @queue << nil
    else
      @queue << frame(1, text)
    end
  end

  # 返回一条文本；暂时没有消息返回 :idle；断开返回 nil
  def pull(wait = 0.5)
    return nil if @closed
    return :idle unless IO.select([@io], nil, nil, wait)
    a, b = need(2).bytes
    size = b & 127
    size = need(2).unpack1('n') if size == 126
    return nil if size > MAX || (b & 128).zero? || (a & 128).zero?
    mask = need(4).bytes
    data = need(size).bytes.each_with_index.map { |c, i| c ^ mask[i & 3] }.pack('C*')
    case a & 15
    when 1 then data.force_encoding('UTF-8')
    when 9
      @queue << frame(10, data)
      :idle
    when 10 then :idle
    end
  rescue EOFError, IOError, SystemCallError
    nil
  end

  def close
    @closed = true
    @queue << nil
    @writer.join(1) || @writer.kill
  end

  private

  def need(n)
    return ''.b if n.zero?
    data = ''.b
    while data.bytesize < n
      raise EOFError unless IO.select([@io], nil, nil, 5)
      data << @io.readpartial(n - data.bytesize)
    end
    data
  end

  def frame(op, text)
    text = text.b
    n = text.bytesize
    head = [128 | op].pack('C')
    head << (n < 126 ? [n].pack('C') : n < 65_536 ? [126, n].pack('Cn') : [127, n].pack('CQ>'))
    head << text
  end

  def pump
    while (data = @queue.pop)
      @io.write(data)
    end
    @io.write(frame(8, ''))
  rescue IOError, SystemCallError
    @closed = true
  end
end
