require "./test_helper"

class HTTPServerTest < Minitest::Test
  private class Client < IO
    getter output = IO::Memory.new

    def initialize(requests : String)
      @input = IO::Memory.new(requests)
    end

    def read(slice : Bytes) : Int32
      @input.read(slice)
    end

    def write(slice : Bytes) : Nil
      @output.write(slice)
    end
  end

  def test_connection_persistence
    [
      {"HTTP/1.1", "", nil, 2},
      {"HTTP/1.0", "", nil, 1},
      {"HTTP/1.0", "Connection: Keep-Alive\r\n", nil, 2},
      {"HTTP/1.1", "Connection: keep-alive, CLOSE\r\n", "keep-alive", 1},
      {"HTTP/1.1", "Connection: Upgrade\r\nUpgrade: example\r\n", nil, 2},
      {"HTTP/1.1", "", "keep-alive, ClOsE", 1},
      {"HTTP/1.1", "", "keep-alive, uPgRaDe", 1},
    ].each do |version, headers, response_connection, expected|
      count = 0

      server = HTTP::Server.new do |context|
        count += 1
        context.response.headers["connection"] = response_connection if response_connection
        context.response.print "ok"
      end

      client = Client.new("GET / #{version}\r\n#{headers}\r\n" * 2)
      server.public_handle_client(client)
      assert_equal expected, count

      if version == "HTTP/1.0" && headers.empty?
        assert_includes client.output.to_s, "connection: close\r\n"
      end
    end
  end

  def test_switching_protocols_stops_http_requests
    count = 0
    server = HTTP::Server.new do |context|
      count += 1
      context.response.upgrade("example") { |_io| }
    end
    server.public_handle_client(Client.new("GET / HTTP/1.1\r\nConnection: Upgrade\r\nUpgrade: example\r\n\r\n" * 2))
    assert_equal 1, count
  end

  def test_close_without_listening
    server = HTTP::Server.new { }
    server.close
    assert server.closed?
    refute server.listening?
  end

  def test_bind_tls_configures_alpn
    server = HTTP::Server.new { |context| context.response.print "success" }
    address = server.bind_tls("127.0.0.1", 0, tls_server_context(alpn: nil))

    async do
      server.listen
    end

    client = new_client(address)
    response = client.get("/")
    assert_equal "HTTP/2.0", response.version
    assert_equal "success", response.body
  ensure
    client.try &.close
    if server
      server.close
      wait
    end
  end
end
