require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec generic/3 and generic/4; see LICENSE.h2spec.
class H2GenericFramesTest < Minitest::Test
  include H2Conformance

  def test_generic_3_1_1_data
    with_peer do |peer|
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(:DATA, :END_STREAM, 1, "test".to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  def test_generic_3_1_2_multiple_data
    with_peer do |peer|
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(:DATA, :None, 1, "test".to_slice)
      peer.send_frame(:DATA, :END_STREAM, 1, "test".to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  def test_generic_3_1_3_padded_data
    with_peer do |peer|
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(:DATA, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::PADDED), 1, Bytes[5, 116, 101, 115, 116, 0, 0, 0, 0, 0])
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  def test_generic_3_2_1_headers
    with_peer do |peer|
      peer.request
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  def test_generic_3_2_2_padded_headers
    with_peer do |peer|
      payload = IO::Memory.new
      payload.write_byte(8_u8)
      payload.write(peer.request_headers)
      payload.write(Bytes.new(8))
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS | HTTP2::Frame::Flags::PADDED), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  def test_generic_3_2_3_priority_headers
    with_peer do |peer|
      payload = IO::Memory.new
      payload.write(Bytes[0, 0, 0, 0, 255])
      payload.write(peer.request_headers)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS | HTTP2::Frame::Flags::PRIORITY), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  def test_generic_4_2_head
    with_peer do |peer|
      peer.request(method: "HEAD")
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  def test_generic_4_4_post_trailers
    with_peer do |peer|
      headers = HTTP::Headers{":method" => "POST", ":scheme" => "http", ":authority" => "localhost", ":path" => "/", "trailer" => "x-test"}
      payload = HTTP2::HPACK::Encoder.new(huffman: false).encode(headers)
      peer.send_frame(:HEADERS, :END_HEADERS, 1, payload)
      peer.send_frame(:DATA, :None, 1, "test".to_slice)
      trailers = HTTP2::HPACK::Encoder.new(huffman: false).encode(HTTP::Headers{"x-test" => "ok"})
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, trailers)
      assert_equal 1, peer.next_frame(:HEADERS).stream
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
      peer.send_frame(:WINDOW_UPDATE, payload: Bytes[0, 0, 0, 1])
      peer.send_frame(:PING, payload: Bytes.new(HTTP2::PING_FRAME_SIZE))
      frame = peer.next_frame(:PING)
      assert_equal 1, frame.flags
      assert_equal Bytes.new(HTTP2::PING_FRAME_SIZE), frame.payload
    end
  end

  def test_generic_3_9_2_stream_window_update
    with_peer do |peer|
      peer.request
      peer.send_frame(:WINDOW_UPDATE, stream: 1, payload: Bytes[0, 0, 0, 1])
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  private def assert_fragmented_headers(multiple)
    with_peer do |peer|
      payload = peer.request_headers
      peer.send_frame(:HEADERS, :END_STREAM, 1, payload[0, 5])
      if multiple
        peer.send_frame(:CONTINUATION, :None, 1, payload[5, 5])
        peer.send_frame(:CONTINUATION, :END_HEADERS, 1, payload[10..])
      else
        peer.send_frame(:CONTINUATION, :END_HEADERS, 1, payload[5..])
      end
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end
end
