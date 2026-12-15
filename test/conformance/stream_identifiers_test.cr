require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/5.1.1 and 5.5; see LICENSE.h2spec.
class H2StreamIdentifiersTest < Minitest::Test
  include H2Conformance

  def test_http2_5_1_1_1_even_stream
    with_peer do |peer|
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 2, peer.request_headers)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_5_1_1_2_decreasing_stream
    skip "Should fail with PROTOCOL_ERROR but we fail with STREAM_CLOSED"

    with_peer do |peer|
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 5, peer.request_headers)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 3, peer.request_headers)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_5_1_2_1_concurrent_stream_limit
    with_peer do |peer|
      limit = peer.settings[HTTP2::Settings::Identifier::MAX_CONCURRENT_STREAMS]?
      skip "Server advertises no concurrent stream limit" unless limit
      peer.send_frame(:SETTINGS, payload: Bytes[0, 4, 0, 0, 0, 0])
      assert_equal 1, peer.next_frame(:SETTINGS).flags

      (limit + 1).times do |i|
        peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), (2 * i + 1).to_u32, peer.request_headers)
      end

      loop do
        frame = peer.read_frame
        next unless frame.type == HTTP2::Frame::Type::RST_STREAM || frame.type == HTTP2::Frame::Type::GOAWAY

        offset = frame.type == HTTP2::Frame::Type::GOAWAY ? 4 : 0
        assert frame.payload.size >= offset + 4
        code = IO::ByteFormat::BigEndian.decode(UInt32, frame.payload[offset, 4])
        assert code.in?(HTTP2::Error::Code::PROTOCOL_ERROR.value, HTTP2::Error::Code::REFUSED_STREAM.value)
        break
      end
    rescue IO::EOFError
      # Upstream accepts connection closure.
    end
  end

  def test_http2_5_5_2_interleaved_extension
    with_peer do |peer|
      peer.send_frame(:HEADERS, :END_STREAM, 1, peer.request_headers)
      peer.send_frame(HTTP2::Frame::Type.new(0x16), payload: Bytes.new(8))
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end
end
