require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/6.7; see LICENSE.h2spec.
class H2PingTest < Minitest::Test
  include H2Conformance

  def test_http2_6_7_1_ping
    with_peer do |peer|
      data = Bytes[104, 50, 115, 112, 101, 99, 0, 0]
      assert_ping(peer, data)
    end
  end

  def test_http2_6_7_2_ack_is_not_answered
    with_peer do |peer|
      peer.send_frame(:PING, HTTP2::Frame::Flags.new(1), payload: "invalid\0".to_slice)
      peer.send_frame(:PING, payload: "h2spec\0\0".to_slice)
      assert_equal "h2spec\0\0".to_slice, peer.next_frame(:PING).payload
    end
  end

  def test_http2_6_7_3_nonzero_stream
    assert_ping_error(1, Bytes.new(HTTP2::PING_FRAME_SIZE), :PROTOCOL_ERROR)
  end

  def test_http2_6_7_4_invalid_size
    assert_ping_error(0, Bytes.new(6), :FRAME_SIZE_ERROR)
  end

  private def assert_ping_error(stream : UInt32, payload, code : HTTP2::Error::Code)
    with_peer do |peer|
      peer.send_frame(:PING, stream: stream, payload: payload)
      assert_connection_error(peer, code)
    end
  end
end
