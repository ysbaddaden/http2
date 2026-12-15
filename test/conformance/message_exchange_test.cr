require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/8.1 and 8.1.2.6; see LICENSE.h2spec.
class H2MessageExchangeTest < Minitest::Test
  include H2Conformance

  def test_http2_8_1_1_trailers_without_end_stream
    with_peer do |peer|
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(:DATA, stream: 1, payload: "test".to_slice)
      trailers = HTTP2::HPACK::Encoder.new(huffman: false).encode(HTTP::Headers{"x-test" => "ok"})
      peer.send_frame(:HEADERS, :END_HEADERS, 1, trailers)
      assert_stream_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_8_1_2_6_1_wrong_content_length
    assert_wrong_length(1)
  end

  def test_http2_8_1_2_6_2_wrong_total_content_length
    assert_wrong_length(2)
  end

  private def assert_wrong_length(count)
    with_peer do |peer|
      headers = HTTP::Headers{":method" => "POST", ":scheme" => "http", ":authority" => "localhost", ":path" => "/", "content-length" => "1"}
      payload = HTTP2::HPACK::Encoder.new(huffman: false).encode(headers)
      peer.send_frame(:HEADERS, :END_HEADERS, 1, payload)
      count.times do |i|
        peer.send_frame(:DATA, i == count - 1 ? HTTP2::Frame::Flags::END_STREAM : HTTP2::Frame::Flags::None, 1, "test".to_slice)
      end
      assert_stream_error(peer, :PROTOCOL_ERROR)
    end
  end
end
