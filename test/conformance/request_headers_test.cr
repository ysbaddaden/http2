require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/8.1.2; see LICENSE.h2spec.
class H2RequestHeadersTest < Minitest::Test
  include H2Conformance

  def test_http2_8_1_2_1_uppercase
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, literal_headers([{":method", "GET"}, {":scheme", "http"}, {":path", "/"}, {":authority", "localhost"}, {"X-TEST", "ok"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  def test_http2_8_1_2_1_1_unknown_pseudo
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, literal_headers([{":method", "GET"}, {":scheme", "http"}, {":path", "/"}, {":authority", "localhost"}, {":test", "ok"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  def test_http2_8_1_2_1_2_response_pseudo
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, literal_headers([{":method", "GET"}, {":scheme", "http"}, {":path", "/"}, {":authority", "localhost"}, {":status", "200"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  def test_http2_8_1_2_1_4_pseudo_after_regular
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, literal_headers([{"x-test", "ok"}, {":method", "GET"}, {":scheme", "http"}, {":path", "/"}, {":authority", "localhost"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  def test_http2_8_1_2_2_1_connection
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, literal_headers([{":method", "GET"}, {":scheme", "http"}, {":path", "/"}, {":authority", "localhost"}, {"connection", "keep-alive"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  def test_http2_8_1_2_2_2_te
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, literal_headers([{":method", "GET"}, {":scheme", "http"}, {":path", "/"}, {":authority", "localhost"}, {"trailers", "test"}, {"te", "trailers, deflate"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  def test_http2_8_1_2_3_1_empty_path
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, literal_headers([{":method", "GET"}, {":scheme", "http"}, {":path", ""}, {":authority", "localhost"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  def test_http2_8_1_2_3_2_missing_method
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, literal_headers([{":path", "/"}, {":authority", "localhost"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  def test_http2_8_1_2_3_3_missing_scheme
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, literal_headers([{":method", "GET"}, {":path", "/"}, {":authority", "localhost"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  def test_http2_8_1_2_3_4_missing_path
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, literal_headers([{":method", "GET"}, {":scheme", "http"}, {":authority", "localhost"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  def test_http2_8_1_2_3_5_duplicate_method
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, literal_headers([{":method", "GET"}, {":scheme", "http"}, {":path", "/"}, {":authority", "localhost"}, {":method", "GET"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  def test_http2_8_1_2_3_6_duplicate_scheme
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, literal_headers([{":method", "GET"}, {":scheme", "http"}, {":path", "/"}, {":authority", "localhost"}, {":scheme", "http"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  def test_http2_8_1_2_3_7_duplicate_path
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, literal_headers([{":method", "GET"}, {":scheme", "http"}, {":path", "/"}, {":authority", "localhost"}, {":path", "/"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  def test_http2_8_1_2_1_3_pseudo_trailer
    with_peer do |peer|
      peer.request(end_stream: false, method: "POST")
      peer.send_frame(0_u8, stream: 1_u32, payload: "test".to_slice)
      peer.send_frame(1_u8, 4_u8, 1_u32, literal_headers([{":method", "POST"}]))
      assert_stream_error(peer, 1_u32)
    end
  end

  private def literal_headers(fields)
    IO::Memory.new.tap do |io|
      fields.each do |name, value|
        # Short literals preserve case, order, and duplicates on the wire.
        raise "Literal too long" unless name.bytesize < 127 && value.bytesize < 127
        io.write_byte(0_u8)
        io.write_byte(name.bytesize.to_u8)
        io << name
        io.write_byte(value.bytesize.to_u8)
        io << value
      end
    end.to_slice
  end
end
