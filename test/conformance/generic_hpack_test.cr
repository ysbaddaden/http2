require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec generic/5; see LICENSE.h2spec.
class H2GenericHPACKTest < Minitest::Test
  include H2Conformance

  # Sends a indexed header field representation
  def test_generic_5_1
    with_peer do |peer|
      representation = Bytes[0xba]
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(representation)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends a literal header field with incremental indexing - indexed name
  def test_generic_5_2
    with_peer do |peer|
      representation = Bytes[0x7a, 0x06, 0x68, 0x32, 0x73, 0x70, 0x65, 0x63]
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(representation)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends a literal header field with incremental indexing - indexed name (with Huffman coding)
  def test_generic_5_3
    with_peer do |peer|
      representation = Bytes[0x7a, 0x84, 0x9c, 0x48, 0xac, 0xa4]
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(representation)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends a literal header field with incremental indexing - new name
  def test_generic_5_4
    with_peer do |peer|
      representation = Bytes[0x40, 0x06, 0x78, 0x2d, 0x74, 0x65, 0x73, 0x74, 0x06, 0x68, 0x32, 0x73, 0x70, 0x65, 0x63]
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(representation)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends a literal header field with incremental indexing - new name (with Huffman coding)
  def test_generic_5_5
    with_peer do |peer|
      representation = Bytes[0x40, 0x85, 0xf2, 0xb2, 0x4a, 0x84, 0xff, 0x84, 0x9c, 0x48, 0xac, 0xa4]
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(representation)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends a literal header field without indexing - indexed name
  def test_generic_5_6
    with_peer do |peer|
      representation = Bytes[0x0f, 0x2b, 0x06, 0x68, 0x32, 0x73, 0x70, 0x65, 0x63]
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(representation)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends a literal header field without indexing - indexed name (with Huffman coding)
  def test_generic_5_7
    with_peer do |peer|
      representation = Bytes[0x0f, 0x2b, 0x84, 0x9c, 0x48, 0xac, 0xa4]
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(representation)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends a literal header field without indexing - new name
  def test_generic_5_8
    with_peer do |peer|
      representation = Bytes[0x00, 0x06, 0x78, 0x2d, 0x74, 0x65, 0x73, 0x74, 0x06, 0x68, 0x32, 0x73, 0x70, 0x65, 0x63]
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(representation)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends a literal header field without indexing - new name (huffman encoded)
  def test_generic_5_9
    with_peer do |peer|
      representation = Bytes[0x00, 0x85, 0xf2, 0xb2, 0x4a, 0x84, 0xff, 0x84, 0x9c, 0x48, 0xac, 0xa4]
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(representation)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends a literal header field never indexed - indexed name
  def test_generic_5_10
    with_peer do |peer|
      representation = Bytes[0x1f, 0x2b, 0x06, 0x68, 0x32, 0x73, 0x70, 0x65, 0x63]
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(representation)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends a literal header field never indexed - indexed name (huffman encoded)
  def test_generic_5_11
    with_peer do |peer|
      representation = Bytes[0x1f, 0x2b, 0x84, 0x9c, 0x48, 0xac, 0xa4]
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(representation)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends a literal header field never indexed - new name
  def test_generic_5_12
    with_peer do |peer|
      representation = Bytes[0x10, 0x06, 0x78, 0x2d, 0x74, 0x65, 0x73, 0x74, 0x06, 0x68, 0x32, 0x73, 0x70, 0x65, 0x63]
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(representation)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends a literal header field never indexed - new name (huffman encoded)
  def test_generic_5_13
    with_peer do |peer|
      representation = Bytes[0x10, 0x85, 0xf2, 0xb2, 0x4a, 0x84, 0xff, 0x84, 0x9c, 0x48, 0xac, 0xa4]
      payload = IO::Memory.new
      payload.write(peer.request_headers)
      payload.write(representation)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends a dynamic table size update
  def test_generic_5_14
    with_peer do |peer|
      representation = Bytes[0x3f, 0x61]
      payload = IO::Memory.new
      payload.write(representation)
      payload.write(peer.request_headers)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  # Sends multiple dynamic table size update
  def test_generic_5_15
    with_peer do |peer|
      representation = Bytes[0x3f, 0x61, 0x3f, 0xe1, 0x1f]
      payload = IO::Memory.new
      payload.write(representation)
      payload.write(peer.request_headers)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end
end
