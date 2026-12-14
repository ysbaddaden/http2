require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/4.2; see LICENSE.h2spec.
class H2FrameSizeTest < Minitest::Test
  include H2Conformance

  def test_http2_4_2_1_maximum_data
    with_peer do |peer|
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(0_u8, 1_u8, 1_u32, Bytes.new(16384, 97_u8))
      assert_equal 1, peer.next_frame(1_u8).stream
    end
  end

  def test_http2_4_2_2_oversized_data
    with_peer do |peer|
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(0_u8, 1_u8, 1_u32, Bytes.new(16385, 97_u8))
      assert_stream_error(peer, 6_u32)
    end
  end

  def test_http2_4_2_3_oversized_headers
    with_peer do |peer|
      headers = HTTP::Headers{":method" => "GET", ":scheme" => "http", ":authority" => "localhost", ":path" => "/"}
      5.times { |i| headers["x-dummy-#{i}"] = "a" * 4000 }
      payload = HTTP2::HPACK::Encoder.new(huffman: false).encode(headers)
      assert payload.size > 16384
      peer.send_frame(1_u8, 5_u8, 1_u32, payload)
      assert_connection_error(peer, 6_u32)
    end
  end

  def test_section_4_2_remote_maximum_does_not_change_receive_limit
    with_peer do |peer|
      assert_equal 16384, peer.settings[5_u16]? || 16384
      # Stall the response so an early NO_ERROR reset cannot precede rejection.
      peer.send_frame(4_u8, payload: Bytes[0, 5, 0, 0, 128, 0, 0, 4, 0, 0, 0, 0])
      assert_equal 1, peer.next_frame(4_u8).flags
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(0_u8, 1_u8, 1_u32, Bytes.new(16385, 97_u8))
      assert_stream_error(peer, 6_u32)
    end
  end
end
