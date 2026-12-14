require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec generic/2; see LICENSE.h2spec.
class H2GenericStreamsTest < Minitest::Test
  include H2Conformance

  def test_generic_2_1_idle_priority
    with_peer do |peer|
      peer.send_frame(2_u8, stream: 1_u32, payload: Bytes[0, 0, 0, 0, 255])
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
      peer.send_frame(3_u8, stream: 1_u32, payload: Bytes[0, 0, 0, 8])
      begin
        assert_ping(peer)
      rescue IO::EOFError
        # Upstream accepts either PING acknowledgement or connection closure.
      end
    end
  end

  def test_generic_2_5_closed_priority
    with_peer do |peer|
      peer.request
      loop do
        frame = peer.read_frame
        break if frame.stream == 1 && (frame.type == 0 || frame.type == 1) && frame.flags & 1 != 0
      end
      peer.send_frame(2_u8, stream: 1_u32, payload: Bytes[0, 0, 0, 0, 255])
      assert_ping(peer)
    end
  end

  private def assert_half_closed_update(priority)
    with_peer do |peer|
      peer.send_frame(4_u8, payload: Bytes[0, 4, 0, 0, 0, 0])
      assert_equal 1, peer.next_frame(4_u8).flags
      peer.request
      if priority
        peer.send_frame(2_u8, stream: 1_u32, payload: Bytes[0, 0, 0, 0, 255])
      end
      peer.send_frame(8_u8, stream: 1_u32, payload: Bytes[0, 0, 0, 1])
      assert_equal 1, peer.next_frame(0_u8).stream
    end
  end

  private def assert_ping(peer)
    peer.send_frame(6_u8, payload: Bytes.new(8))
    frame = peer.next_frame(6_u8)
    assert_equal 1, frame.flags
    assert_equal Bytes.new(8), frame.payload
  end
end
