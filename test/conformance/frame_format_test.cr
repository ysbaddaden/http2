require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/4.1; see LICENSE.h2spec.
class H2FrameFormatTest < Minitest::Test
  include H2Conformance

  def test_http2_4_1_1_unknown_type
    with_peer do |peer|
      peer.send_frame(HTTP2::Frame::Type.new(0x16), payload: Bytes.new(8))
      peer.send_frame(:PING, payload: Bytes.new(HTTP2::PING_FRAME_SIZE))
      assert_ping_ack(peer)
    end
  end

  def test_http2_4_1_2_undefined_flags
    with_peer do |peer|
      peer.send_frame(:PING, HTTP2::Frame::Flags.new(0x16), payload: Bytes.new(HTTP2::PING_FRAME_SIZE))
      assert_ping_ack(peer)
    end
  end

  def test_http2_4_1_3_reserved_bit
    with_peer do |peer|
      peer.send_frame(:PING, HTTP2::Frame::Flags.new(0x16), 0x80000000, Bytes.new(HTTP2::PING_FRAME_SIZE))
      assert_ping_ack(peer)
    end
  end
end
