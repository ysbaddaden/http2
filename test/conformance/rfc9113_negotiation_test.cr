require "./test_helper"

class H2RFC9113NegotiationTest < Minitest::Test
  include H2Conformance

  def test_section_3_2_server_negotiates_h2
    with_tls_server do |address|
      with_tls_socket(address) do |socket|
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
      with_tls_socket(address, tls_client_context(alpn: nil)) do |socket|
        assert_nil socket.alpn_protocol
        socket << "GET / HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n"
        socket.flush
        assert_equal "HTTP/1.1 200 OK\r\n", socket.gets(chomp: false)
      end
    end
  end

  def test_section_3_2_server_requires_alpn_for_http2_over_tls
    with_tls_server do |address|
      with_tls_socket(address, tls_client_context(alpn: nil)) do |socket|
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
      with_tls_socket(address, tls_client_context(alpn: nil)) do |socket|
        socket <<
          "GET / HTTP/1.1\r\n" \
          "Host: localhost\r\n" \
          "Connection: Upgrade, HTTP2-Settings, close\r\n" \
          "Upgrade: h2c\r\n" \
          "HTTP2-Settings: \r\n\r\n"
        socket.flush
        assert_equal "HTTP/1.1 200 OK\r\n", socket.gets(chomp: false)
      end
    end
  end

  def test_section_3_2_client_uses_negotiated_h2
    with_tls_server do |address|
      client = new_client(address)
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
    with_tls_server(tls_server_context(alpn: "h2")) do |address|
      client = new_client(address, protocol: :h2)
      begin
        response = client.get("/")
        assert_equal "HTTP/2.0", response.version
        assert_equal "success", response.body
      ensure
        client.close
      end
    end

    with_tls_server(tls_server_context(alpn: nil)) do |address|
      client = new_client(address, protocol: :h2)
      begin
        response = client.get("/")
        assert_equal "HTTP/1.1", response.version
        assert_equal "success", response.body
      ensure
        client.close
      end
    end
  end

  def test_section_3_2_client_falls_back_without_alpn
    with_tls_server(tls_server_context(alpn: nil)) do |address|
      client = new_client(address)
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
    with_tls_server(tls_server_context(tls13: true)) do |address|
      with_tls_socket(address, tls_client_context(tls13: true)) do |socket|
        assert_equal "h2", socket.alpn_protocol
        peer = H2Conformance::Peer.new(socket)
        peer.handshake
        peer.request
        assert_equal 1, peer.next_frame(:HEADERS).stream
        assert_equal "success", String.new(peer.next_frame(:DATA).payload)
      end
    end
  end
end
