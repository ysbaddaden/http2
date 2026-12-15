require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/6.9.1 and 6.5.3/1; see LICENSE.h2spec.
class H2FlowControlTest < Minitest::Test
  include H2Conformance

  def test_http2_6_9_1_1_small_window
    assert_small_window(Bytes[0, 4, 0, 0, 0, 1])
  end

  def test_http2_6_5_3_1_settings_order
    assert_small_window(Bytes[0, 4, 0, 0, 0, 100, 0, 4, 0, 0, 0, 1])
  end

  def test_http2_6_9_1_2_connection_overflow
    with_peer do |peer|
      2.times do
        peer.send_frame(:WINDOW_UPDATE, payload: Bytes[127, 255, 255, 255])
      end
      frame = peer.next_frame(:GOAWAY)
      assert frame.payload.size >= 8
      assert_equal HTTP2::Error::Code::FLOW_CONTROL_ERROR.value, IO::ByteFormat::BigEndian.decode(UInt32, frame.payload[4, 4])
    end
  end

  def test_http2_6_9_1_3_stream_overflow
    with_peer do |peer|
      peer.request(end_stream: false)
      2.times do
        peer.send_frame(:WINDOW_UPDATE, stream: 1, payload: Bytes[127, 255, 255, 255])
      end
      frame = peer.next_frame(:RST_STREAM)
      assert_equal 1, frame.stream
      assert_equal HTTP2::Error::Code::FLOW_CONTROL_ERROR.value, IO::ByteFormat::BigEndian.decode(UInt32, frame.payload)
    end
  end

  def test_http2_6_9_2_1_window_change_after_headers
    with_peer do |peer|
      peer.send_frame(:SETTINGS, payload: Bytes[0, 4, 0, 0, 0, 0])
      assert_equal 1, peer.next_frame(:SETTINGS).flags
      peer.request
      peer.send_frame(:SETTINGS, payload: Bytes[0, 4, 0, 0, 0, 1])
      frame = peer.next_frame(:DATA)
      assert_equal 1, frame.stream
      assert_equal 1, frame.payload.size
    end
  end

  def test_http2_6_9_2_2_negative_window
    with_peer do |peer|
      peer.send_frame(:SETTINGS, payload: Bytes[0, 4, 0, 0, 0, 3])
      assert_equal 1, peer.next_frame(:SETTINGS).flags
      peer.request
      assert_equal 3, peer.next_frame(:DATA).payload.size
      peer.send_frame(:SETTINGS, payload: Bytes[0, 4, 0, 0, 0, 2])
      assert_equal 1, peer.next_frame(:SETTINGS).flags
      peer.send_frame(:WINDOW_UPDATE, stream: 1, payload: Bytes[0, 0, 0, 2])
      frame = peer.next_frame(:DATA)
      assert_equal 1, frame.stream
      assert_equal 1, frame.payload.size
    end
  end

  private def assert_small_window(settings)
    with_peer do |peer|
      peer.send_frame(:SETTINGS, payload: settings)
      assert_equal 1, peer.next_frame(:SETTINGS).flags
      peer.request
      frame = peer.next_frame(:DATA)
      assert_equal 1, frame.stream
      assert_equal 1, frame.payload.size
    end
  end
end
