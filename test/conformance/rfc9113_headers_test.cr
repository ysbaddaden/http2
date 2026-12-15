require "../test_helper"
require "../support/h2_peer"

class H2RFC9113HeadersTest < Minitest::Test
  include H2Conformance

  def test_section_8_2_1_invalid_field_names
    [
      "",
      "x test",
      "x:test",
      "x\tname",
      "x\u007f",
      "xé",
      "xTest",
    ].each do |name|
      assert_malformed_field(name, "ok")
    end
  end

  def test_section_8_2_1_invalid_field_values
    [
      "a\0b",
      "a\rb",
      "a\nb",
      " value",
      "value ",
      "\tvalue",
      "value\t",
    ].each do |value|
      assert_malformed_field("x-test", value)
    end
  end

  def test_section_8_2_1_internal_whitespace_is_valid
    with_peer do |peer|
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, field_payload(peer, "x-test", "a \tb"))
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  def test_section_8_2_2_connection_specific_fields
    [
      "connection",
      "proxy-connection",
      "keep-alive",
      "transfer-encoding",
      "upgrade",
    ].each do |name|
      assert_malformed_field(name, "test")
    end
  end

  def test_section_8_3_duplicate_authority
    assert_malformed_field(":authority", "localhost")
  end

  def test_section_8_3_1_conflicting_host_and_authority
    [
      {"example.com", "other.example"},
      {"example.com:81", "example.com"},
      {"example.com", "example.com:443"},
    ].each do |authority, host|
      payload = HTTP2::HPACK::Encoder.new(huffman: false).encode(HTTP::Headers{
        ":method"    => "GET",
        ":scheme"    => "http",
        ":authority" => authority,
        ":path"      => "/",
        "host"       => host,
      })
      with_peer do |peer|
        peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload)
        assert_stream_error(peer, :PROTOCOL_ERROR)
      end
    end
  end

  def test_section_8_3_1_equivalent_host_and_authority
    [
      {"http", "example.com", "example.com"},
      {"http", "EXAMPLE.com:80", "example.COM"},
      {"https", "example.com", "EXAMPLE.COM:443"},
      {"http", "[::1]:80", "[::1]"},
    ].each do |scheme, authority, host|
      payload = HTTP2::HPACK::Encoder.new(huffman: false).encode(HTTP::Headers{
        ":method"    => "GET",
        ":scheme"    => scheme,
        ":authority" => authority,
        ":path"      => "/",
        "host"       => host,
      })
      with_peer do |peer|
        peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload)
        assert_equal 1, peer.next_frame(:HEADERS).stream
      end
    end
  end

  def test_section_8_1_trailers_are_validated
    [
      {":method", "POST"},
      {"x-test", " value"},
    ].each do |name, value|
      with_peer do |peer|
        peer.request(end_stream: false, method: "POST")
        peer.send_frame(:DATA, stream: 1, payload: "test".to_slice)
        peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, field_payload(peer, name, value, request: false))
        assert_stream_error(peer, :PROTOCOL_ERROR)
      end
    end
  end

  private def assert_malformed_field(name, value)
    with_peer do |peer|
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, field_payload(peer, name, value))
      assert_stream_error(peer, :PROTOCOL_ERROR)
    end
  end

  private def field_payload(peer, name, value, request = true)
    payload = IO::Memory.new
    payload.write(peer.request_headers) if request
    payload.write(literal_headers([{name, value}]))
    payload.to_slice
  end
end
