require "socket"
require "openssl"
require "../test_helper"
require "../../src/client"
require "../../src/server"

module H2Conformance
  private class Server < HTTP::Server
    def handle_client(io)
      super(io)
    end
  end

  class Peer
    record Frame, type : HTTP2::Frame::Type, flags : UInt8, stream : UInt32, payload : Bytes

    getter settings = {} of HTTP2::Settings::Identifier => UInt32

    def initialize(@io : IO)
    end

    def send_frame(type : HTTP2::Frame::Type, flags : HTTP2::Frame::Flags = :none, stream : UInt32 = 0, payload = Bytes.empty)
      @io.write_bytes((payload.size.to_u32 << 8) | type.to_u8, IO::ByteFormat::BigEndian)
      @io.write_byte(flags.to_u8)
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
      Frame.new(HTTP2::Frame::Type.new((header & 255).to_i), flags, stream, payload)
    end

    def request_headers(method = "GET")
      headers = HTTP::Headers{
        ":method"    => method,
        ":scheme"    => "http",
        ":authority" => "localhost",
        ":path"      => "/",
      }
      HTTP2::HPACK::Encoder.new(huffman: false).encode(headers)
    end

    def request(end_stream = true, method = "GET")
      flags = HTTP2::Frame::Flags::END_HEADERS
      flags |= HTTP2::Frame::Flags::END_STREAM if end_stream
      send_frame(:HEADERS, flags, 1, request_headers(method))
    end

    def send_raw(bytes)
      @io.write(bytes)
      @io.flush
    end

    def send_preface
      @io << HTTP2::CLIENT_PREFACE
    end

    def handshake
      send_preface
      send_frame(:SETTINGS)
      settings = ack = false

      until settings && ack
        frame = read_frame
        raise "Expected SETTINGS during handshake" unless frame.type == HTTP2::Frame::Type::SETTINGS

        if frame.flags & 1 == 0
          settings = true
          payload = IO::Memory.new(frame.payload)

          (frame.payload.size // 6).times do
            id = HTTP2::Settings::Identifier.new(payload.read_bytes(UInt16, IO::ByteFormat::BigEndian))
            @settings[id] = payload.read_bytes(UInt32, IO::ByteFormat::BigEndian)
          end

          send_frame(:SETTINGS, :END_STREAM)
        else
          ack = true
        end
      end
    end

    def wait_stream_end(stream : UInt32 = 1)
      loop do
        frame = read_frame
        return if frame.stream == stream && (frame.type == HTTP2::Frame::Type::DATA || frame.type == HTTP2::Frame::Type::HEADERS) && frame.flags & HTTP2::Frame::Flags::END_STREAM.value != 0
      end
    end

    def next_frame(type : HTTP2::Frame::Type)
      deadline = Time.instant + 2.seconds
      loop do
        raise "Timed out waiting for frame #{type}" if Time.instant >= deadline
        frame = read_frame
        return frame if frame.type == type
      end
    end
  end

  # Forge a HPACK payload, deliberately allowing malformed headers.
  private def literal_headers(fields)
    IO::Memory.new.tap do |io|
      fields.each do |name, value|
        # Short literals preserve case, order, and duplicates on the wire.
        raise "Literal too long" unless name.bytesize < 127 && value.bytesize < 127

        io.write_byte(0_u8)
        io.write_byte(name.bytesize.to_u8)
        io << name
        io.write_byte(value.bytesize.to_u8)
        io << value
      end
    end.to_slice
  end

  private def assert_ping_ack(peer, data = Bytes.new(HTTP2::PING_FRAME_SIZE))
    frame = peer.next_frame(:PING)
    assert_equal 1, frame.flags
    assert_equal 0, frame.stream
    assert_equal data, frame.payload
  end

  private def assert_ping(peer, data = Bytes.new(HTTP2::PING_FRAME_SIZE))
    peer.send_frame(:PING, payload: data)
    assert_ping_ack(peer, data)
  end

  private def assert_ping_or_close(peer, data = "h2spec\0\0".to_slice)
    assert_ping(peer, data)
  rescue IO::EOFError
    # Upstream accepts either PING acknowledgement or connection closure.
  end

  def assert_connection_error(peer, *codes : HTTP2::Error::Code)
    loop do
      frame = peer.read_frame
      next unless frame.type == HTTP2::Frame::Type::GOAWAY

      assert frame.payload.size >= 8
      code = HTTP2::Error::Code.new(IO::ByteFormat::BigEndian.decode(UInt32, frame.payload[4, 4]))
      assert codes.includes?(code), "Unexpected GOAWAY error #{code}, expected #{codes}"
      return
    end
  rescue IO::EOFError
    # h2spec also accepts connection closure.
  end

  def assert_stream_error(peer, *codes : HTTP2::Error::Code)
    loop do
      frame = peer.read_frame
      next unless frame.type == HTTP2::Frame::Type::RST_STREAM || frame.type == HTTP2::Frame::Type::GOAWAY

      offset = frame.type == HTTP2::Frame::Type::GOAWAY ? 4 : 0
      assert frame.payload.size >= offset + 4
      assert_equal 1, frame.stream if frame.type == HTTP2::Frame::Type::RST_STREAM
      code = HTTP2::Error::Code.new(IO::ByteFormat::BigEndian.decode(UInt32, frame.payload[offset, 4]))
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

    spawn(name: "test-server") do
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

  private record TLSInfo, version : String, cipher : String, hostname : String?

  private def tls_server_context(alpn : String? = "h2", tls13 = false)
    context = OpenSSL::SSL::Context::Server.new
    context.certificate_chain = "ssl/server.crt"
    context.private_key = "ssl/server.key"
    context.alpn_protocol = alpn if alpn
    context.add_options(OpenSSL::SSL::Options::NO_TLS_V1 | OpenSSL::SSL::Options::NO_TLS_V1_1 | OpenSSL::SSL::Options::NO_TLS_V1_2) if tls13
    context
  end

  private def tls_client_context(alpn : String? = "h2", tls13 = false)
    context = OpenSSL::SSL::Context::Client.new
    context.verify_mode = OpenSSL::SSL::VerifyMode::NONE
    context.alpn_protocol = alpn if alpn
    context.add_options(OpenSSL::SSL::Options::NO_TLS_V1 | OpenSSL::SSL::Options::NO_TLS_V1_1 | OpenSSL::SSL::Options::NO_TLS_V1_2) if tls13
    context
  end

  private def with_tls_server(context = tls_server_context, &)
    server = Server.new { |ctx| ctx.response.print "success" }
    listener = TCPServer.new("127.0.0.1", 0)
    result = Channel(TLSInfo | Exception).new(1)

    spawn(name: "tls-server") do
      tcp = listener.accept
      tcp.read_timeout = 2.seconds
      tcp.write_timeout = 2.seconds

      begin
        socket = OpenSSL::SSL::Socket::Server.new(tcp, context, sync_close: true)
      rescue ex
        result.send(ex)
        tcp.close
        next
      end

      result.send(TLSInfo.new(socket.tls_version, socket.cipher, socket.hostname))
      server.handle_client(socket)
    end

    yield listener.local_address, result
  ensure
    listener.try &.close
  end

  private def with_tls_socket(address, context = tls_client_context, &)
    tcp = TCPSocket.new(address.address, address.port)
    tcp.read_timeout = 2.seconds
    tcp.write_timeout = 2.seconds
    socket = OpenSSL::SSL::Socket::Client.new(tcp, context, sync_close: true)
    yield socket
  ensure
    socket.try &.close
    tcp.try &.close
  end

  private def new_client(address, tls = OpenSSL::SSL::Context::Client.insecure, protocol : HTTP::Client::Protocol = :h2c)
    client = HTTP::Client.new(address.address, address.port, tls: tls, protocol: protocol)
    client.read_timeout = 2.seconds
    client.write_timeout = 2.seconds
    client
  end
end
