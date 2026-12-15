require "./test_helper"

class H2RFC9113TLSTest < Minitest::Test
  include H2Conformance

  def test_section_9_2_client_sends_sni
    with_tls_server(tls_server_context) do |address, result|
      client = HTTP::Client.new("localhost", address.port, tls: tls_client_context)
      client.read_timeout = 2.seconds
      client.write_timeout = 2.seconds

      begin
        response = client.get("/")
        assert_equal "HTTP/2.0", response.version
        assert_equal "success", response.body
        info = result.receive
        raise info if info.is_a?(Exception)
        assert_equal "localhost", info.hostname
      ensure
        client.close
      end
    end
  end

  def test_section_9_2_2_tls12_required_cipher
    server_tls = tls_server_context
    server_tls.add_options(OpenSSL::SSL::Options::NO_TLS_V1_3)
    server_tls.ciphers = "ECDHE-RSA-AES128-GCM-SHA256"

    client_tls = tls_client_context
    client_tls.add_options(OpenSSL::SSL::Options::NO_TLS_V1_3)
    client_tls.ciphers = "ECDHE-RSA-AES128-GCM-SHA256"

    with_tls_server(server_tls) do |address, result|
      with_tls_socket(address, client_tls) do |socket|
        assert_equal "TLSv1.2", socket.tls_version
        assert_equal "ECDHE-RSA-AES128-GCM-SHA256", socket.cipher
        assert_equal "h2", socket.alpn_protocol

        peer = H2Conformance::Peer.new(socket)
        peer.handshake
        peer.request
        assert_equal 1, peer.next_frame(:HEADERS).stream

        info = result.receive
        raise info if info.is_a?(Exception)

        assert_equal "TLSv1.2", info.version
      end
    end
  end

  def test_section_9_2_server_defaults_reject_tls_below_12
    [OpenSSL::SSL::Options::NO_TLS_V1_1, OpenSSL::SSL::Options::NO_TLS_V1].each do |disabled|
      old_client = OpenSSL::SSL::Context::Client.insecure
      old_client.security_level = 0
      old_client.add_options(disabled | OpenSSL::SSL::Options::NO_TLS_V1_2 | OpenSSL::SSL::Options::NO_TLS_V1_3)
      old_client.alpn_protocol = "h2"

      with_tls_server(tls_server_context) do |address, result|
        assert_raises(OpenSSL::SSL::Error) do
          with_tls_socket(address, old_client) { |_socket| flunk "Negotiated TLS below 1.2" }
        end
        assert result.receive.is_a?(OpenSSL::SSL::Error)
      end
    end
  end

  def test_section_9_2_client_defaults_reject_tls_below_12
    [OpenSSL::SSL::Options::NO_TLS_V1_1, OpenSSL::SSL::Options::NO_TLS_V1].each do |disabled|
      old_server = tls_server_context
      old_server.security_level = 0
      old_server.remove_options(OpenSSL::SSL::Options::NO_TLS_V1 | OpenSSL::SSL::Options::NO_TLS_V1_1)
      old_server.add_options(disabled | OpenSSL::SSL::Options::NO_TLS_V1_2 | OpenSSL::SSL::Options::NO_TLS_V1_3)

      with_tls_server(old_server) do |address, result|
        client = new_client(address, tls: tls_client_context)
        begin
          assert_raises(OpenSSL::SSL::Error) { client.get("/") }
          assert result.receive.is_a?(OpenSSL::SSL::Error)
        ensure
          client.close
        end
      end
    end
  end
end
