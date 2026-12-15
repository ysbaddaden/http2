require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/6.5 and 6.5.2; see LICENSE.h2spec.
class H2SettingsTest < Minitest::Test
  include H2Conformance

  def test_http2_6_5_1_ack_payload
    with_peer do |peer|
      peer.send_frame(:SETTINGS, HTTP2::Frame::Flags.new(1), 0, Bytes[0])
      assert_connection_error(peer, :FRAME_SIZE_ERROR)
    end
  end

  def test_http2_6_5_2_nonzero_stream
    with_peer do |peer|
      peer.send_frame(:SETTINGS, :None, 1, Bytes[0, 3, 0, 0, 0, 100])
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_5_3_invalid_size
    with_peer do |peer|
      peer.send_frame(:SETTINGS, :None, 0, Bytes[0, 3, 0])
      assert_connection_error(peer, :PROTOCOL_ERROR, :FRAME_SIZE_ERROR)
    end
  end

  def test_http2_6_5_2_1_enable_push
    with_peer do |peer|
      peer.send_frame(:SETTINGS, :None, 0, Bytes[0, 2, 0, 0, 0, 2])
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_5_2_2_initial_window
    with_peer do |peer|
      peer.send_frame(:SETTINGS, :None, 0, Bytes[0, 4, 128, 0, 0, 0])
      assert_connection_error(peer, :FLOW_CONTROL_ERROR)
    end
  end

  def test_http2_6_5_2_3_small_frame_size
    with_peer do |peer|
      peer.send_frame(:SETTINGS, :None, 0, Bytes[0, 5, 0, 0, 63, 255])
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_5_2_4_large_frame_size
    with_peer do |peer|
      peer.send_frame(:SETTINGS, :None, 0, Bytes[0, 5, 1, 0, 0, 0])
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_5_2_5_unknown_setting
    with_peer do |peer|
      peer.send_frame(:SETTINGS, payload: Bytes[0, 255, 0, 0, 0, 1])
      peer.send_frame(:PING, payload: Bytes.new(HTTP2::PING_FRAME_SIZE))
      frame = peer.next_frame(:PING)
      assert_equal 1, frame.flags
      assert_equal Bytes.new(HTTP2::PING_FRAME_SIZE), frame.payload
    end
  end

  def test_http2_6_5_3_2_acknowledgement
    with_peer do |peer|
      peer.send_frame(:SETTINGS, payload: Bytes[0, 2, 0, 0, 0, 0])
      frame = peer.next_frame(:SETTINGS)
      assert_equal 1, frame.flags
      assert_equal 0, frame.stream
      assert frame.payload.empty?
    end
  end
end
