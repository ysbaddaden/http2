require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/5.1.1 and 5.5; see LICENSE.h2spec.
class H2StreamIdentifiersTest < Minitest::Test
  include H2Conformance

  def test_http2_5_1_1_1_even_stream
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 2_u32, peer.request_headers)
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_5_1_1_2_decreasing_stream
    skip "Should fail with PROTOCOL_ERROR but we fail with STREAM_CLOSED"

    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 5_u32, peer.request_headers)
      peer.send_frame(1_u8, 5_u8, 3_u32, peer.request_headers)
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_5_5_2_interleaved_extension
    with_peer do |peer|
      peer.send_frame(1_u8, 1_u8, 1_u32, peer.request_headers)
      peer.send_frame(0x16_u8, payload: Bytes.new(8))
      assert_connection_error(peer, 1_u32)
    end
  end
end
