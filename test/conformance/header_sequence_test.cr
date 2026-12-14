require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/6.1, 6.2, and 6.10; see LICENSE.h2spec.
class H2HeaderSequenceTest < Minitest::Test
  include H2Conformance

  def test_http2_6_1_1_zero_stream
    with_peer do |peer|
      peer.send_frame(0_u8, 1_u8, payload: "test".to_slice)
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_6_1_2_closed_stream
    with_peer do |peer|
      peer.request(method: "POST")
      peer.send_frame(0_u8, 1_u8, 1_u32, "test".to_slice)
      assert_stream_error(peer, 5_u32)
    end
  end

  def test_http2_6_1_3_invalid_padding
    with_peer do |peer|
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(0_u8, 9_u8, 1_u32, Bytes[6, 84, 101, 115, 116])
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_6_2_1_interleaved_priority
    with_peer do |peer|
      peer.send_frame(1_u8, 0_u8, 1_u32, peer.request_headers)
      peer.send_frame(2_u8, 0_u8, 1_u32, Bytes[0, 0, 0, 0, 255])
      peer.send_frame(9_u8, 4_u8, 1_u32)
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_6_2_2_interleaved_headers
    with_peer do |peer|
      peer.send_frame(1_u8, 0_u8, 1_u32, peer.request_headers)
      peer.send_frame(1_u8, 5_u8, 3_u32, peer.request_headers)
      peer.send_frame(9_u8, 4_u8, 1_u32)
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_6_2_3_zero_stream
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 0_u32, peer.request_headers)
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_6_2_4_invalid_padding
    with_peer do |peer|
      headers = peer.request_headers
      payload = Bytes.new(headers.size + 1)
      payload[0] = (headers.size + 2).to_u8
      payload[1, headers.size].copy_from(headers)
      peer.send_frame(1_u8, 13_u8, 1_u32, payload)
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_6_10_2_interleaved_data
    with_peer do |peer|
      peer.send_frame(1_u8, 0_u8, 1_u32, peer.request_headers("POST"))
      peer.send_frame(9_u8, 0_u8, 1_u32)
      peer.send_frame(0_u8, 1_u8, 1_u32, "test".to_slice)
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_6_10_3_zero_stream
    with_peer do |peer|
      peer.send_frame(1_u8, 1_u8, 1_u32, peer.request_headers)
      peer.send_frame(9_u8, 4_u8)
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_6_10_4_after_complete_headers
    with_peer do |peer|
      peer.request
      peer.send_frame(9_u8, 4_u8, 1_u32)
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_6_10_5_after_complete_continuation
    with_peer do |peer|
      peer.send_frame(1_u8, 1_u8, 1_u32, peer.request_headers)
      peer.send_frame(9_u8, 4_u8, 1_u32)
      peer.send_frame(9_u8, 4_u8, 1_u32)
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_6_10_6_after_data
    with_peer do |peer|
      peer.send_frame(1_u8, 0_u8, 1_u32, peer.request_headers("POST"))
      peer.send_frame(0_u8, 1_u8, 1_u32, "test".to_slice)
      peer.send_frame(9_u8, 0_u8, 1_u32)
      peer.send_frame(9_u8, 4_u8)
      assert_connection_error(peer, 1_u32)
    end
  end

  def test_http2_6_10_1_multiple_continuations
    with_peer do |peer|
      peer.send_frame(1_u8, 1_u8, 1_u32, peer.request_headers)
      extra = HTTP2::HPACK::Encoder.new(huffman: false).encode(HTTP::Headers{"x-dummy" => "a" * 4000})
      peer.send_frame(9_u8, 0_u8, 1_u32, extra)
      peer.send_frame(9_u8, 4_u8, 1_u32, extra)
      assert_equal 1, peer.next_frame(1_u8).stream
    end
  end
end
