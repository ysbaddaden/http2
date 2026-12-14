require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/5.1; see LICENSE.h2spec.
class H2StreamStatesTest < Minitest::Test
  include H2Conformance

  def test_http2_5_1_1_idle_data
    with_peer do |peer|
      peer.send_frame(0_u8, 1_u8, 1_u32, "test".to_slice)
      assert_stream_error(peer, 1_u32, 5_u32)
    end
  end

  def test_http2_5_1_3_idle_window
    with_peer do |peer|
      peer.send_frame(8_u8, stream: 1_u32, payload: Bytes[0, 0, 0, 100])
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_5_1_4_idle_continuation
    with_peer do |peer|
      peer.send_frame(9_u8, 4_u8, 1_u32, peer.request_headers)
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_5_1_6_half_closed_1
    with_peer do |peer|
      peer.request
      peer.send_frame(1_u8, 5_u8, 1_u32, peer.request_headers)
      assert_stream_error(peer, 5_u32)
    end
  end

  def test_http2_5_1_7_half_closed_9
    with_peer do |peer|
      peer.request
      peer.send_frame(9_u8, 5_u8, 1_u32, peer.request_headers)
      assert_stream_error(peer, 5_u32, 1_u32)
    end
  end

  def test_http2_5_1_8_reset_0
    with_peer do |peer|
      peer.request(end_stream: false)
      peer.send_frame(3_u8, stream: 1_u32, payload: Bytes[0, 0, 0, 8])
      peer.send_frame(0_u8, 1_u8, 1_u32, "test".to_slice)
      assert_stream_error(peer, 5_u32)
    end
  end

  def test_http2_5_1_9_reset_1
    with_peer do |peer|
      peer.request(end_stream: false)
      peer.send_frame(3_u8, stream: 1_u32, payload: Bytes[0, 0, 0, 8])
      peer.send_frame(1_u8, 4_u8, 1_u32, peer.request_headers)
      assert_stream_error(peer, 5_u32)
    end
  end

  def test_http2_5_1_10_reset_9
    with_peer do |peer|
      peer.request(end_stream: false)
      peer.send_frame(3_u8, stream: 1_u32, payload: Bytes[0, 0, 0, 8])
      peer.send_frame(9_u8, 4_u8, 1_u32, peer.request_headers)
      assert_stream_error(peer, 5_u32, 1_u32)
    end
  end

  def test_http2_5_1_11_closed_0
    with_peer do |peer|
      peer.request
      loop do
        frame = peer.read_frame
        break if frame.stream == 1 && (frame.type == 0 || frame.type == 1) && frame.flags & 1 != 0
      end
      peer.send_frame(0_u8, 1_u8, 1_u32, "test".to_slice)
      assert_stream_error(peer, 5_u32)
    end
  end

  def test_http2_5_1_12_closed_1
    with_peer do |peer|
      peer.request
      loop do
        frame = peer.read_frame
        break if frame.stream == 1 && (frame.type == 0 || frame.type == 1) && frame.flags & 1 != 0
      end
      peer.send_frame(1_u8, 5_u8, 1_u32, peer.request_headers)
      assert_connection_error(peer, 5_u32)
    end
  end

  def test_http2_5_1_13_closed_9
    with_peer do |peer|
      peer.request
      loop do
        frame = peer.read_frame
        break if frame.stream == 1 && (frame.type == 0 || frame.type == 1) && frame.flags & 1 != 0
      end
      peer.send_frame(9_u8, 5_u8, 1_u32, peer.request_headers)
      assert_connection_error(peer, 5_u32, 1_u32)
    end
  end
end
