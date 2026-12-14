require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/4.1; see LICENSE.h2spec.
class H2FrameFormatTest < Minitest::Test
  include H2Conformance

  def test_http2_4_1_1_unknown_type
    with_peer do |peer|
      peer.send_frame(0x16_u8, payload: Bytes.new(8))
      peer.send_frame(6_u8, payload: Bytes.new(8))
      assert_ping_ack(peer)
    end
  end

  def test_http2_4_1_2_undefined_flags
    with_peer do |peer|
      peer.send_frame(6_u8, 0x16_u8, payload: Bytes.new(8))
      assert_ping_ack(peer)
    end
  end

  def test_http2_4_1_3_reserved_bit
    with_peer do |peer|
      peer.send_frame(6_u8, 0x16_u8, 0x80000000_u32, Bytes.new(8))
      assert_ping_ack(peer)
    end
  end

  private def assert_ping_ack(peer)
    frame = peer.next_frame(6_u8)
    assert_equal 1, frame.flags
    assert_equal 0, frame.stream
    assert_equal Bytes.new(8), frame.payload
  end
end
