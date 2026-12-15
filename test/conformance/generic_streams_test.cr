require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec generic/2; see LICENSE.h2spec.
class H2GenericStreamsTest < Minitest::Test
  include H2Conformance

  def test_generic_2_1_idle_priority
    with_peer do |peer|
      peer.send_frame(:PRIORITY, stream: 1, payload: Bytes[0, 0, 0, 0, 255])
      assert_ping(peer)
    end
  end

  def test_generic_2_2_half_closed_window_update
    assert_half_closed_update(priority: false)
  end

  def test_generic_2_3_half_closed_priority
    assert_half_closed_update(priority: true)
  end

  def test_generic_2_4_half_closed_reset
    with_peer do |peer|
      peer.request
      peer.send_frame(:RST_STREAM, stream: 1, payload: Bytes[0, 0, 0, 8])
      assert_ping_or_close(peer, Bytes.new(HTTP2::PING_FRAME_SIZE))
    end
  end

  def test_generic_2_5_closed_priority
    with_peer do |peer|
      peer.request
      peer.wait_stream_end
      peer.send_frame(:PRIORITY, stream: 1, payload: Bytes[0, 0, 0, 0, 255])
      assert_ping(peer)
    end
  end

  private def assert_half_closed_update(priority)
    with_peer do |peer|
      peer.send_frame(:SETTINGS, payload: Bytes[0, 4, 0, 0, 0, 0])
      assert_equal 1, peer.next_frame(:SETTINGS).flags
      peer.request
      if priority
        peer.send_frame(:PRIORITY, stream: 1, payload: Bytes[0, 0, 0, 0, 255])
      end
      peer.send_frame(:WINDOW_UPDATE, stream: 1, payload: Bytes[0, 0, 0, 1])
      assert_equal 1, peer.next_frame(:DATA).stream
    end
  end
end
