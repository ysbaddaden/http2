require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/5.1; see LICENSE.h2spec.
class H2StreamStatesTest < Minitest::Test
  include H2Conformance

  def test_http2_5_1_1_idle_data
    with_peer do |peer|
      peer.send_frame(:DATA, :END_STREAM, 1, "test".to_slice)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_5_1_3_idle_window
    with_peer do |peer|
      peer.send_frame(:WINDOW_UPDATE, stream: 1, payload: Bytes[0, 0, 0, 100])
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_5_1_4_idle_continuation
    with_peer do |peer|
      peer.send_frame(:CONTINUATION, :END_HEADERS, 1, peer.request_headers)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_5_1_6_half_closed_1
    with_peer do |peer|
      peer.send_frame(:SETTINGS, payload: Bytes[0, 4, 0, 0, 0, 0])
      assert_equal 1, peer.next_frame(:SETTINGS).flags
      peer.request
      peer.next_frame(:HEADERS)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, peer.request_headers)
      assert_stream_error(peer, :STREAM_CLOSED)
    end
  end

  def test_http2_5_1_7_half_closed_9
    with_peer do |peer|
      peer.send_frame(:SETTINGS, payload: Bytes[0, 4, 0, 0, 0, 0])
      assert_equal 1, peer.next_frame(:SETTINGS).flags
      peer.request
      peer.next_frame(:HEADERS)
      peer.send_frame(:CONTINUATION, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, peer.request_headers)
      assert_connection_error(peer, :STREAM_CLOSED, :PROTOCOL_ERROR)
    end
  end

  def test_http2_5_1_8_reset_0
    with_peer do |peer|
      peer.request(end_stream: false)
      peer.send_frame(:RST_STREAM, stream: 1, payload: Bytes[0, 0, 0, 8])
      peer.send_frame(:DATA, :END_STREAM, 1, "test".to_slice)
      assert_closed_stream_handling(peer, stream_error: true)
    end
  end

  def test_http2_5_1_9_reset_1
    with_peer do |peer|
      peer.request(end_stream: false)
      peer.send_frame(:RST_STREAM, stream: 1, payload: Bytes[0, 0, 0, 8])
      peer.send_frame(:HEADERS, :END_HEADERS, 1, peer.request_headers)
      assert_closed_stream_handling(peer)
    end
  end

  def test_http2_5_1_10_reset_9
    with_peer do |peer|
      peer.request(end_stream: false)
      peer.send_frame(:RST_STREAM, stream: 1, payload: Bytes[0, 0, 0, 8])
      peer.send_frame(:CONTINUATION, :END_HEADERS, 1, peer.request_headers)
      assert_connection_error(peer, :STREAM_CLOSED, :PROTOCOL_ERROR)
    end
  end

  def test_http2_5_1_11_closed_0
    with_peer do |peer|
      peer.request
      loop do
        frame = peer.read_frame
        break if frame.stream == 1 && (frame.type == HTTP2::Frame::Type::DATA || frame.type == HTTP2::Frame::Type::HEADERS) && frame.flags & HTTP2::Frame::Flags::END_STREAM.value != 0
      end
      peer.send_frame(:DATA, :END_STREAM, 1, "test".to_slice)
      assert_closed_stream_handling(peer, stream_error: true)
    end
  end

  def test_http2_5_1_12_closed_1
    with_peer do |peer|
      peer.request
      loop do
        frame = peer.read_frame
        break if frame.stream == 1 && (frame.type == HTTP2::Frame::Type::DATA || frame.type == HTTP2::Frame::Type::HEADERS) && frame.flags & HTTP2::Frame::Flags::END_STREAM.value != 0
      end
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, peer.request_headers)
      assert_closed_stream_handling(peer)
    end
  end

  def test_http2_5_1_13_closed_9
    with_peer do |peer|
      peer.request
      loop do
        frame = peer.read_frame
        break if frame.stream == 1 && (frame.type == HTTP2::Frame::Type::DATA || frame.type == HTTP2::Frame::Type::HEADERS) && frame.flags & HTTP2::Frame::Flags::END_STREAM.value != 0
      end
      peer.send_frame(:CONTINUATION, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, peer.request_headers)
      assert_connection_error(peer, :STREAM_CLOSED, :PROTOCOL_ERROR)
    end
  end

  private def assert_closed_stream_handling(peer, stream_error = false)
    # Section 5.1 permits minimal processing and discard instead of an error.
    data = "closed\0\0".to_slice
    peer.send_frame(:PING, payload: data)
    loop do
      frame = peer.read_frame
      case frame.type
      when HTTP2::Frame::Type::PING
        assert_equal 0, frame.stream
        assert_equal 1, frame.flags
        assert_equal data, frame.payload
        return
      when HTTP2::Frame::Type::RST_STREAM, HTTP2::Frame::Type::GOAWAY
        if frame.type == HTTP2::Frame::Type::RST_STREAM
          assert stream_error, "Expected a connection error for HEADERS on a closed stream"
          assert_equal 1, frame.stream
        else
          assert_equal 0, frame.stream
        end
        offset = frame.type == HTTP2::Frame::Type::GOAWAY ? 4 : 0
        assert frame.payload.size >= offset + 4
        assert_equal HTTP2::Error::Code::STREAM_CLOSED.value, IO::ByteFormat::BigEndian.decode(UInt32, frame.payload[offset, 4])
        return
      end
    end
  rescue IO::EOFError
    # Connection closure is also permitted.
  end
end
