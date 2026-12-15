require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/6.3, 6.4, and 6.9; see LICENSE.h2spec.
class H2ControlFramesTest < Minitest::Test
  include H2Conformance

  def test_http2_6_3_1_zero_stream
    with_peer do |peer|
      peer.send_frame(:PRIORITY, stream: 0, payload: Bytes[0, 0, 0, 0, 255])
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_3_2_invalid_length
    with_peer do |peer|
      peer.request(end_stream: false)
      peer.send_frame(:PRIORITY, stream: 1, payload: Bytes[128, 0, 0, 1])
      assert_stream_error(peer, :FRAME_SIZE_ERROR)
    end
  end

  def test_http2_6_4_1_zero_stream
    with_peer do |peer|
      peer.send_frame(:RST_STREAM, stream: 0, payload: Bytes[0, 0, 0, 8])
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_4_2_idle_stream
    with_peer do |peer|
      peer.send_frame(:RST_STREAM, stream: 1, payload: Bytes[0, 0, 0, 8])
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_4_3_invalid_length
    with_peer do |peer|
      peer.request(end_stream: false)
      peer.send_frame(:RST_STREAM, stream: 1, payload: Bytes[0, 0, 0])
      assert_connection_error(peer, :FRAME_SIZE_ERROR)
    end
  end

  def test_http2_6_9_1_zero_increment
    with_peer do |peer|
      peer.send_frame(:WINDOW_UPDATE, stream: 0, payload: Bytes[0, 0, 0, 0])
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_9_2_zero_stream_increment
    with_peer do |peer|
      peer.request(end_stream: false)
      peer.send_frame(:WINDOW_UPDATE, stream: 1, payload: Bytes[0, 0, 0, 0])
      assert_stream_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_9_3_invalid_length
    with_peer do |peer|
      peer.send_frame(:WINDOW_UPDATE, stream: 0, payload: Bytes[0, 0, 1])
      assert_connection_error(peer, :FRAME_SIZE_ERROR)
    end
  end
end
