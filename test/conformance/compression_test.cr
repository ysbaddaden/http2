require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/4.3/1 and hpack; see LICENSE.h2spec.
class H2CompressionTest < Minitest::Test
  include H2Conformance

  def test_http2_4_3_1_truncated_literal
    with_peer do |peer|
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, Bytes[0x40])
      assert_connection_error(peer, :COMPRESSION_ERROR)
    end
  end

  def test_hpack_6_1_1_zero_index
    assert_invalid_representation(Bytes[0x80])
  end

  def test_hpack_5_2_1_long_padding
    assert_invalid_representation(Bytes[0x00, 0x85, 0xf2, 0xb2, 0x4a, 0x84, 0xff, 0x84, 0x49, 0x50, 0x9f, 0xff])
  end

  def test_hpack_5_2_2_zero_padding
    assert_invalid_representation(Bytes[0x00, 0x85, 0xf2, 0xb2, 0x4a, 0x84, 0xff, 0x83, 0x49, 0x50, 0x90])
  end

  def test_hpack_5_2_3_eos
    assert_invalid_representation(Bytes[0x00, 0x85, 0xf2, 0xb2, 0x4a, 0x84, 0xff, 0x87, 0x49, 0x51, 0xff, 0xff, 0xff, 0xfa, 0x7f])
  end

  def test_hpack_2_3_3_1_invalid_index
    assert_invalid_representation(Bytes[0xc6])
  end

  def test_hpack_2_3_3_2_invalid_literal_index
    assert_invalid_representation(Bytes[0x7f, 0x07, 0x00])
  end

  def test_hpack_4_2_1_late_table_update
    assert_invalid_representation(Bytes[0x21])
  end

  def test_hpack_6_3_1_oversized_table_update
    with_peer do |peer|
      payload = IO::Memory.new
      payload.write(Bytes[0x3f, 0xe2, 0x1f]) # 4097, above the default table limit.
      payload.write(peer.request_headers)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_connection_error(peer, :COMPRESSION_ERROR)
    end
  end

  private def assert_invalid_representation(bytes)
    with_peer do |peer|
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(bytes)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_connection_error(peer, :COMPRESSION_ERROR)
    end
  end
end
