require "socket"
require "openssl"
require "../../src/server"

module H2Conformance
  private class Server < HTTP::Server
    def handle_client(io)
      super(io)
    end
  end

  class Peer
    record Frame, type : UInt8, flags : UInt8, stream : UInt32, payload : Bytes

    getter settings = {} of UInt16 => UInt32

    def initialize(@io : IO)
    end

    def send_frame(type : UInt8, flags = 0_u8, stream = 0_u32, payload = Bytes.empty)
      @io.write_bytes((payload.size.to_u32 << 8) | type, IO::ByteFormat::BigEndian)
      @io.write_byte(flags)
      @io.write_bytes(stream, IO::ByteFormat::BigEndian)
      @io.write(payload)
      @io.flush
    end

    def read_frame
      header = @io.read_bytes(UInt32, IO::ByteFormat::BigEndian)
      flags = @io.read_byte.not_nil!
      stream = @io.read_bytes(UInt32, IO::ByteFormat::BigEndian)
      payload = Bytes.new((header >> 8).to_i)
      @io.read_fully(payload)
      Frame.new((header & 255).to_u8, flags, stream, payload)
    end

    def request_headers(method = "GET")
      headers = HTTP::Headers{":method" => method, ":scheme" => "http", ":authority" => "localhost", ":path" => "/"}
      HTTP2::HPACK::Encoder.new(huffman: false).encode(headers)
    end

    def request(end_stream = true, method = "GET")
      send_frame(1_u8, end_stream ? 5_u8 : 4_u8, 1_u32, request_headers(method))
    end

    def send_raw(bytes)
      @io.write(bytes)
      @io.flush
    end

    def send_preface
      @io << "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
    end

    def handshake
      send_preface
      send_frame(4_u8)
      settings = ack = false
      until settings && ack
        frame = read_frame
        raise "Expected SETTINGS during handshake" unless frame.type == 4
        if frame.flags & 1 == 0
          settings = true
          payload = IO::Memory.new(frame.payload)
          (frame.payload.size // 6).times do
            id = payload.read_bytes(UInt16, IO::ByteFormat::BigEndian)
            @settings[id] = payload.read_bytes(UInt32, IO::ByteFormat::BigEndian)
          end
          send_frame(4_u8, 1_u8)
        else
          ack = true
        end
      end
    end

    def next_frame(type : UInt8)
      deadline = Time.instant + 2.seconds
      loop do
        raise "Timed out waiting for frame #{type}" if Time.instant >= deadline
        frame = read_frame
        return frame if frame.type == type
      end
    end
  end

  def assert_connection_error(peer, *codes)
    loop do
      frame = peer.read_frame
      next unless frame.type == 7
      assert frame.payload.size >= 8
      code = IO::ByteFormat::BigEndian.decode(UInt32, frame.payload[4, 4])
      assert codes.includes?(code), "Unexpected GOAWAY error #{code}, expected #{codes}"
      return
    end
  rescue IO::EOFError
    # h2spec also accepts connection closure.
  end

  def assert_stream_error(peer, *codes)
    loop do
      frame = peer.read_frame
      next unless frame.type == 3 || frame.type == 7
      offset = frame.type == 7 ? 4 : 0
      assert frame.payload.size >= offset + 4
      assert_equal 1, frame.stream if frame.type == 3
      code = IO::ByteFormat::BigEndian.decode(UInt32, frame.payload[offset, 4])
      assert codes.includes?(code), "Unexpected error #{code}, expected #{codes}"
      return
    end
  rescue IO::EOFError
    # h2spec also accepts connection closure.
  end

  def with_peer(handshake = true, tls = ENV["TLS"]? == "1", &)
    server = Server.new { |context| context.response.print "success" }
    listener = TCPServer.new("127.0.0.1", 0)
    address = listener.local_address

    if tls
      server_tls = OpenSSL::SSL::Context::Server.new
      server_tls.certificate_chain = "ssl/server.crt"
      server_tls.private_key = "ssl/server.key"
      server_tls.alpn_protocol = "h2"
    end

    spawn do
      accepted = listener.accept
      accepted.read_timeout = 2.seconds
      accepted.write_timeout = 2.seconds
      if server_tls
        server.handle_client(OpenSSL::SSL::Socket::Server.new(accepted, server_tls, sync_close: true))
      else
        server.handle_client(accepted)
      end
    end

    socket = TCPSocket.new(address.address, address.port)
    socket.read_timeout = 2.seconds
    socket.write_timeout = 2.seconds

    if tls
      client_tls = OpenSSL::SSL::Context::Client.insecure
      client_tls.alpn_protocol = "h2"
      transport = OpenSSL::SSL::Socket::Client.new(socket, client_tls, sync_close: true)
    else
      transport = socket
    end

    peer = Peer.new(transport)
    peer.handshake if handshake

    yield peer
  ensure
    transport.try &.close
    socket.try &.close
    listener.try &.close
  end
end
