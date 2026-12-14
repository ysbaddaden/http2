require "../test_helper"
require "../support/h2_peer"

class H2RFC9113HeadersTest < Minitest::Test
  include H2Conformance

  def test_section_8_2_1_invalid_field_names
    ["", "x test", "x:test", "x\tname", "x\u007f", "xé", "xTest"].each do |name|
      assert_malformed_field(name, "ok")
    end
  end

  def test_section_8_2_1_invalid_field_values
    ["a\0b", "a\rb", "a\nb", " value", "value ", "\tvalue", "value\t"].each do |value|
      assert_malformed_field("x-test", value)
    end
  end

  def test_section_8_2_1_internal_whitespace_is_valid
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, field_payload(peer, "x-test", "a \tb"))
      assert_equal 1, peer.next_frame(1_u8).stream
    end
  end

  def test_section_8_2_2_connection_specific_fields
    ["connection", "proxy-connection", "keep-alive", "transfer-encoding", "upgrade"].each do |name|
      assert_malformed_field(name, "test")
    end
  end

  def test_section_8_3_duplicate_authority
    assert_malformed_field(":authority", "localhost")
  end

  def test_section_8_1_trailers_are_validated
    [{":method", "POST"}, {"x-test", " value"}].each do |name, value|
      with_peer do |peer|
        peer.request(end_stream: false, method: "POST")
        peer.send_frame(0_u8, stream: 1_u32, payload: "test".to_slice)
        peer.send_frame(1_u8, 5_u8, 1_u32, field_payload(peer, name, value, request: false))
        assert_stream_error(peer, 1_u32)
      end
    end
  end

  private def assert_malformed_field(name, value)
    with_peer do |peer|
      peer.send_frame(1_u8, 5_u8, 1_u32, field_payload(peer, name, value))
      assert_stream_error(peer, 1_u32)
    end
  end

  private def field_payload(peer, name, value, request = true)
    payload = IO::Memory.new
    payload.write(peer.request_headers) if request
    payload.write_byte(0_u8)
    payload.write_byte(name.bytesize.to_u8)
    payload << name
    payload.write_byte(value.bytesize.to_u8)
    payload << value
    payload.to_slice
  end
end
