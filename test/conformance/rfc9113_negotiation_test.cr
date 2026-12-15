require "../test_helper"
require "../support/h2_peer"
require "../../src/client"

class H2RFC9113NegotiationTest < Minitest::Test
  private class Server < HTTP::Server
    def handle_client(io)
      super(io)
    end
  end

  def test_section_3_2_server_negotiates_h2
    with_tls_server do |address|
      with_socket(address, "h2") do |socket|
        assert_equal "h2", socket.alpn_protocol
        peer = H2Conformance::Peer.new(socket)
        peer.handshake
        peer.request
        assert_equal 1, peer.next_frame(:HEADERS).stream
      end
    end
  end

  def test_section_3_2_server_preserves_http1_without_alpn
    with_tls_server do |address|
      with_socket(address, nil) do |socket|
        assert_nil socket.alpn_protocol
        socket << "GET / HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n"
        socket.flush
        assert_equal "HTTP/1.1 200 OK\r\n", socket.gets(chomp: false)
      end
    end
  end

  def test_section_3_2_server_requires_alpn_for_http2_over_tls
    with_tls_server do |address|
      with_socket(address, nil) do |socket|
        peer = H2Conformance::Peer.new(socket)
        peer.send_preface
        peer.send_frame(:SETTINGS)
        # A TLS connection without h2 negotiation must not start HTTP/2.
        first = socket.read_byte
        assert first.nil? || first == 'H'.ord, "Server started HTTP/2 without ALPN"
      end
    end
  end

  def test_section_3_3_server_ignores_h2c_upgrade_over_tls
    with_tls_server do |address|
      with_socket(address, nil) do |socket|
        socket << "GET / HTTP/1.1\r\nHost: localhost\r\n" \
                  "Connection: Upgrade, HTTP2-Settings, close\r\n" \
                  "Upgrade: h2c\r\nHTTP2-Settings: \r\n\r\n"
        socket.flush
        assert_equal "HTTP/1.1 200 OK\r\n", socket.gets(chomp: false)
      end
    end
  end

  def test_section_3_2_client_uses_negotiated_h2
    with_tls_server do |address|
      client = HTTP::Client.new(address.address, address.port,
        tls: OpenSSL::SSL::Context::Client.insecure)
      client.read_timeout = 2.seconds
      client.write_timeout = 2.seconds
      begin
        response = client.get("/")
        assert_equal "HTTP/2.0", response.version
        assert_equal "success", response.body
      ensure
        client.close
      end
    end
  end

  def test_section_3_2_explicit_h2_client_uses_negotiated_protocol
    ["h2", nil].each do |alpn|
      with_tls_server(alpn: alpn) do |address|
        client = HTTP::Client.new(address.address, address.port,
          tls: OpenSSL::SSL::Context::Client.insecure, protocol: :h2)
        client.read_timeout = 2.seconds
        client.write_timeout = 2.seconds
        begin
          response = client.get("/")
          assert_equal alpn ? "HTTP/2.0" : "HTTP/1.1", response.version
          assert_equal "success", response.body
        ensure
          client.close
        end
      end
    end
  end

  def test_section_3_2_client_falls_back_without_alpn
    with_tls_server(alpn: nil) do |address|
      client = HTTP::Client.new(address.address, address.port,
        tls: OpenSSL::SSL::Context::Client.insecure)
      client.read_timeout = 2.seconds
      client.write_timeout = 2.seconds
      begin
        response = client.get("/")
        assert_equal "HTTP/1.1", response.version
        assert_equal "success", response.body
      ensure
        client.close
      end
    end
  end

  def test_section_9_2_3_tls13_http2_exchange
    with_tls_server(tls13: true) do |address|
      with_socket(address, "h2", tls13: true) do |socket|
        assert_equal "h2", socket.alpn_protocol
        peer = H2Conformance::Peer.new(socket)
        peer.handshake
        peer.request
        assert_equal 1, peer.next_frame(:HEADERS).stream
        assert_equal "success", String.new(peer.next_frame(:DATA).payload)
      end
    end
  end

  private def with_tls_server(tls13 = false, alpn : String? = "h2", &)
    context = OpenSSL::SSL::Context::Server.new
    context.add_options(OpenSSL::SSL::Options::NO_TLS_V1 | OpenSSL::SSL::Options::NO_TLS_V1_1 | OpenSSL::SSL::Options::NO_TLS_V1_2) if tls13
    context.certificate_chain = "ssl/server.crt"
    context.private_key = "ssl/server.key"
    context.alpn_protocol = alpn if alpn
    server = Server.new { |ctx| ctx.response.print "success" }
    listener = TCPServer.new("127.0.0.1", 0)
    spawn do
      tcp = listener.accept
      tcp.read_timeout = 2.seconds
      tcp.write_timeout = 2.seconds
      server.handle_client(OpenSSL::SSL::Socket::Server.new(tcp, context, sync_close: true))
    end
    yield listener.local_address
  ensure
    listener.try &.close
  end

  private def with_socket(address, alpn : String?, tls13 = false, &)
    context = OpenSSL::SSL::Context::Client.insecure
    context.add_options(OpenSSL::SSL::Options::NO_TLS_V1 | OpenSSL::SSL::Options::NO_TLS_V1_1 | OpenSSL::SSL::Options::NO_TLS_V1_2) if tls13
    context.alpn_protocol = alpn if alpn
    tcp = TCPSocket.new(address.address, address.port)
    tcp.read_timeout = 2.seconds
    tcp.write_timeout = 2.seconds
    socket = OpenSSL::SSL::Socket::Client.new(tcp, context, sync_close: true)
    yield socket
  ensure
    socket.try &.close
    tcp.try &.close
  end
end
