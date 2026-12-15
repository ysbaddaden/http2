require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/5.4.1, 6.8, 7, and 8.2; see LICENSE.h2spec.
class H2ConnectionErrorsTest < Minitest::Test
  include H2Conformance

  def test_http2_5_4_1_1_connection_closes
    with_peer do |peer|
      peer.send_frame(:PING, stream: 3, payload: Bytes.new(HTTP2::PING_FRAME_SIZE))
      assert_raises(IO::EOFError) do
        loop { peer.read_frame }
      end
    end
  end

  def test_http2_5_4_1_2_goaway_before_close
    # Section 5.4.1 recommends GOAWAY; this retains upstream strict mode.
    with_peer do |peer|
      peer.send_frame(:PING, stream: 3, payload: Bytes.new(HTTP2::PING_FRAME_SIZE))
      assert_equal 0, peer.next_frame(:GOAWAY).stream
    end
  end

  def test_http2_6_8_1_nonzero_goaway_stream
    with_peer do |peer|
      peer.send_frame(:GOAWAY, stream: 1, payload: Bytes.new(8))
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_7_1_unknown_goaway_code
    with_peer do |peer|
      peer.send_frame(:GOAWAY, payload: Bytes[0, 0, 0, 0, 0, 0, 0, 255])
      assert_ping_or_close(peer, "h2spec\0\0".to_slice)
    end
  end

  def test_http2_7_2_unknown_reset_code
    with_peer do |peer|
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(:RST_STREAM, stream: 1, payload: Bytes[0, 0, 0, 255])
      assert_ping_or_close(peer, Bytes.new(HTTP2::PING_FRAME_SIZE))
    end
  end

  def test_http2_8_2_1_client_push
    with_peer do |peer|
      payload = IO::Memory.new
      payload.write_bytes(3_u32, IO::ByteFormat::BigEndian)
      payload.write(peer.request_headers)
      peer.send_frame(:PUSH_PROMISE, :END_HEADERS, 1, payload.to_slice)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  private def assert_ping_or_close(peer, data)
    peer.send_frame(:PING, payload: data)
    loop do
      frame = peer.read_frame
      next unless frame.type == HTTP2::Frame::Type::PING
      assert_equal 1, frame.flags
      assert_equal data, frame.payload
      return
    end
  rescue IO::EOFError
    # Upstream accepts either PING acknowledgement or connection closure.
  end
end
