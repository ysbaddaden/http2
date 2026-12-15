require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/6.1, 6.2, and 6.10; see LICENSE.h2spec.
class H2HeaderSequenceTest < Minitest::Test
  include H2Conformance

  def test_http2_6_1_1_zero_stream
    with_peer do |peer|
      peer.send_frame(:DATA, :END_STREAM, payload: "test".to_slice)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_1_2_closed_stream
    with_peer do |peer|
      peer.request(method: "POST")
      peer.send_frame(:DATA, :END_STREAM, 1, "test".to_slice)
      assert_stream_error(peer, :STREAM_CLOSED)
    end
  end

  def test_http2_6_1_3_invalid_padding
    with_peer do |peer|
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(:DATA, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::PADDED), 1, Bytes[6, 84, 101, 115, 116])
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_2_1_interleaved_priority
    with_peer do |peer|
      peer.send_frame(:HEADERS, :None, 1, peer.request_headers)
      peer.send_frame(:PRIORITY, :None, 1, Bytes[0, 0, 0, 0, 255])
      peer.send_frame(:CONTINUATION, :END_HEADERS, 1)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_2_2_interleaved_headers
    with_peer do |peer|
      peer.send_frame(:HEADERS, :None, 1, peer.request_headers)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 3, peer.request_headers)
      peer.send_frame(:CONTINUATION, :END_HEADERS, 1)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_2_3_zero_stream
    with_peer do |peer|
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 0, peer.request_headers)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_2_4_invalid_padding
    with_peer do |peer|
      headers = peer.request_headers
      payload = Bytes.new(headers.size + 1)
      payload[0] = (headers.size + 2).to_u8
      payload[1, headers.size].copy_from(headers)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS | HTTP2::Frame::Flags::PADDED), 1, payload)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_10_2_interleaved_data
    with_peer do |peer|
      peer.send_frame(:HEADERS, :None, 1, peer.request_headers("POST"))
      peer.send_frame(:CONTINUATION, :None, 1)
      peer.send_frame(:DATA, :END_STREAM, 1, "test".to_slice)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_10_3_zero_stream
    with_peer do |peer|
      peer.send_frame(:HEADERS, :END_STREAM, 1, peer.request_headers)
      peer.send_frame(:CONTINUATION, :END_HEADERS)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_10_4_after_complete_headers
    with_peer do |peer|
      peer.request
      peer.send_frame(:CONTINUATION, :END_HEADERS, 1)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_10_5_after_complete_continuation
    with_peer do |peer|
      peer.send_frame(:HEADERS, :END_STREAM, 1, peer.request_headers)
      peer.send_frame(:CONTINUATION, :END_HEADERS, 1)
      peer.send_frame(:CONTINUATION, :END_HEADERS, 1)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_10_6_after_data
    with_peer do |peer|
      peer.send_frame(:HEADERS, :None, 1, peer.request_headers("POST"))
      peer.send_frame(:DATA, :END_STREAM, 1, "test".to_slice)
      peer.send_frame(:CONTINUATION, :None, 1)
      peer.send_frame(:CONTINUATION, :END_HEADERS)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_6_10_1_multiple_continuations
    with_peer do |peer|
      peer.send_frame(:HEADERS, :END_STREAM, 1, peer.request_headers)
      extra = HTTP2::HPACK::Encoder.new(huffman: false).encode(HTTP::Headers{"x-dummy" => "a" * 4000})
      peer.send_frame(:CONTINUATION, :None, 1, extra)
      peer.send_frame(:CONTINUATION, :END_HEADERS, 1, extra)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end
end
