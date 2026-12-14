require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec generic/3 and generic/4; see LICENSE.h2spec.
class H2GenericFramesTest < Minitest::Test
  include H2Conformance

  def test_generic_3_1_1_data
    with_peer do |peer|
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(0_u8, 1_u8, 1_u32, "test".to_slice)
      assert_equal 1, peer.next_frame(1_u8).stream
    end
  end

  def test_generic_3_1_2_multiple_data
    with_peer do |peer|
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(0_u8, 0_u8, 1_u32, "test".to_slice)
      peer.send_frame(0_u8, 1_u8, 1_u32, "test".to_slice)
      assert_equal 1, peer.next_frame(1_u8).stream
    end
  end

  def test_generic_3_1_3_padded_data
    with_peer do |peer|
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(0_u8, 9_u8, 1_u32, Bytes[5, 116, 101, 115, 116, 0, 0, 0, 0, 0])
      assert_equal 1, peer.next_frame(1_u8).stream
    end
  end

  def test_generic_3_2_1_headers
    with_peer do |peer|
      peer.request
      assert_equal 1, peer.next_frame(1_u8).stream
    end
  end

  def test_generic_3_2_2_padded_headers
    with_peer do |peer|
      payload = IO::Memory.new
      payload.write_byte(8_u8)
      payload.write(peer.request_headers)
      payload.write(Bytes.new(8))
      peer.send_frame(1_u8, 13_u8, 1_u32, payload.to_slice)
      assert_equal 1, peer.next_frame(1_u8).stream
    end
  end

  def test_generic_3_2_3_priority_headers
    with_peer do |peer|
      payload = IO::Memory.new
      payload.write(Bytes[0, 0, 0, 0, 255])
      payload.write(peer.request_headers)
      peer.send_frame(1_u8, 0x25_u8, 1_u32, payload.to_slice)
      assert_equal 1, peer.next_frame(1_u8).stream
    end
  end

  def test_generic_4_2_head
    with_peer do |peer|
      peer.request(method: "HEAD")
      assert_equal 1, peer.next_frame(1_u8).stream
    end
  end

  def test_generic_4_4_post_trailers
    with_peer do |peer|
      headers = HTTP::Headers{":method" => "POST", ":scheme" => "http", ":authority" => "localhost", ":path" => "/", "trailer" => "x-test"}
      payload = HTTP2::HPACK::Encoder.new(huffman: false).encode(headers)
      peer.send_frame(1_u8, 4_u8, 1_u32, payload)
      peer.send_frame(0_u8, 0_u8, 1_u32, "test".to_slice)
      trailers = HTTP2::HPACK::Encoder.new(huffman: false).encode(HTTP::Headers{"x-test" => "ok"})
      peer.send_frame(1_u8, 5_u8, 1_u32, trailers)
      assert_equal 1, peer.next_frame(1_u8).stream
    end
  end

  def test_generic_3_10_1_continuation
    assert_fragmented_headers(false)
  end

  def test_generic_3_10_2_multiple_continuations
    assert_fragmented_headers(true)
  end

  def test_generic_3_9_1_connection_window_update
    with_peer do |peer|
      peer.send_frame(8_u8, payload: Bytes[0, 0, 0, 1])
      peer.send_frame(6_u8, payload: Bytes.new(8))
      frame = peer.next_frame(6_u8)
      assert_equal 1, frame.flags
      assert_equal Bytes.new(8), frame.payload
    end
  end

  def test_generic_3_9_2_stream_window_update
    with_peer do |peer|
      peer.request
      peer.send_frame(8_u8, stream: 1_u32, payload: Bytes[0, 0, 0, 1])
      assert_equal 1, peer.next_frame(1_u8).stream
    end
  end

  private def assert_fragmented_headers(multiple)
    with_peer do |peer|
      payload = peer.request_headers
      peer.send_frame(1_u8, 1_u8, 1_u32, payload[0, 5])
      if multiple
        peer.send_frame(9_u8, 0_u8, 1_u32, payload[5, 5])
        peer.send_frame(9_u8, 4_u8, 1_u32, payload[10..])
      else
        peer.send_frame(9_u8, 4_u8, 1_u32, payload[5..])
      end
      assert_equal 1, peer.next_frame(1_u8).stream
    end
  end
end
