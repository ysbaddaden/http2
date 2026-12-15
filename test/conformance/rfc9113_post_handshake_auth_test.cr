require "./test_helper"

lib LibSSL
  fun SSL_CTX_set_post_handshake_auth(ctx : LibSSL::SSLContext, enabled : Int32) : Void
  fun SSL_verify_client_post_handshake(ssl : LibSSL::SSL) : Int32
  fun SSL_do_handshake(ssl : LibSSL::SSL) : Int32
end

class H2PostHandshakeAuthTest < Minitest::Test
  include H2Conformance

  def test_section_9_2_3_rejects_post_handshake_certificate_request
    client = nil
    with_peer do |address|
      client = new_client(address, tls: pha_tls_client_context)
      assert_raises(Exception, "HTTP2 connection has been closed") { client.get("/") }
    end
  ensure
    client.try &.close
  end

  def test_section_9_2_3_rejects_certificate_request_during_data_payload
    tcp = socket = connection = nil
    with_peer(during_payload: true) do |address|
      tcp = TCPSocket.new(address.address, address.port)
      tcp.read_timeout = 2.seconds
      tcp.write_timeout = 2.seconds
      socket = OpenSSL::SSL::Socket::Client.new(tcp, pha_tls_client_context, sync_close: true)
      connection = HTTP2::Connection.new(socket, :client)
      connection.write_client_preface
      connection.write_settings
      connection.receive
      stream = connection.streams.create
      stream.send_headers(HTTP::Headers{
        ":method" => "GET", ":path" => "/", ":scheme" => "https", ":authority" => "localhost",
      })
      loop do
        break if connection.receive.try(&.type) == HTTP2::Frame::Type::HEADERS
      end
      error = assert_raises(HTTP2::Error) { connection.receive }
      assert_equal HTTP2::Error::Code::PROTOCOL_ERROR, error.code
      connection.close(error)
    end
  ensure
    connection.try &.close
    socket.try &.close
    tcp.try &.close
  end

  private def pha_tls_client_context
    context = tls_client_context
    LibSSL.SSL_CTX_set_post_handshake_auth(context, 1)
    context
  end

  private def with_peer(during_payload = false, &)
    server_tls = tls_server_context(tls13: true)
    server_tls.verify_mode = OpenSSL::SSL::VerifyMode.new(9) # PEER | POST_HANDSHAKE

    listener = TCPServer.new("127.0.0.1", 0)
    done = Channel(Exception?).new(1)

    spawn do
      begin
        tcp = listener.accept
        tcp.read_timeout = 2.seconds
        tcp.write_timeout = 2.seconds
        socket = OpenSSL::SSL::Socket::Server.new(tcp, server_tls, sync_close: true)
        socket.read_fully(Bytes.new(24))
        peer = H2Conformance::Peer.new(socket)
        peer.send_frame(:SETTINGS)

        loop do
          frame = peer.read_frame
          peer.send_frame(:SETTINGS, :END_STREAM) if frame.type == HTTP2::Frame::Type::SETTINGS && frame.flags == 0
          break if frame.type == HTTP2::Frame::Type::HEADERS
        end

        if during_payload
          peer.send_frame(:HEADERS, :END_HEADERS, 1, Bytes[0x88])
          peer.send_raw(Bytes[0, 0, 1, 0, 1, 0, 0, 0, 1])
        end

        raise "PHA request failed" unless LibSSL.SSL_verify_client_post_handshake(socket.@ssl) == 1
        raise "PHA send failed" unless LibSSL.SSL_do_handshake(socket.@ssl) == 1

        if during_payload
          socket.write_byte(42)
          socket.flush
        else
          peer.send_frame(:HEADERS, HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS, 1, Bytes[0x88])
        end

        frame = peer.next_frame(:GOAWAY)

        raise "Expected PROTOCOL_ERROR" unless IO::ByteFormat::BigEndian.decode(UInt32, frame.payload[4, 4]) == 1
        done.send(nil)
      rescue ex
        done.send(ex)
      ensure
        begin
          socket.try &.close
        rescue IO::Error | OpenSSL::SSL::Error
          # The probe deliberately leaves TLS authentication unfinished.
        end
        tcp.try &.close
      end
    end

    yield listener.local_address
    error = done.receive
    raise error if error
  ensure
    listener.try &.close
  end
end
