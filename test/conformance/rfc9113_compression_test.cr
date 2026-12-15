require "io/stapled"
require "../test_helper"
require "../support/h2_peer"

class H2RFC9113CompressionTest < Minitest::Test
  include H2Conformance

  def test_section_4_3_1_remote_setting_controls_response_encoder
    with_peer do |peer|
      peer.send_frame(:SETTINGS, payload: Bytes[0, 1, 0, 0, 0, 0])
      assert_equal 1, peer.next_frame(:SETTINGS).flags
      peer.request
      payload = peer.next_frame(:HEADERS).payload
      assert_equal 0x20, payload[0]
      assert_equal "200", HTTP2::HPACK::Decoder.new(0).decode(payload)[":status"]
    end
  end

  def test_section_4_3_1_remote_setting_does_not_limit_request_decoder
    with_peer do |peer|
      peer.send_frame(:SETTINGS, payload: Bytes[0, 1, 0, 0, 0, 0])
      peer.next_frame(:SETTINGS)
      payload = IO::Memory.new
      payload.write(Bytes[0x3f, 0xe1, 0x1f]) # 4096 remains the server's advertised limit.
      payload.write(peer.request_headers)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 1, payload.to_slice)
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  def test_section_4_3_1_successive_settings_preserve_smallest_size
    with_peer do |peer|
      [0_u32, 128_u32].each do |size|
        payload = IO::Memory.new
        payload.write_bytes(HTTP2::Settings::Identifier::HEADER_TABLE_SIZE.value, IO::ByteFormat::BigEndian)
        payload.write_bytes(size, IO::ByteFormat::BigEndian)
        peer.send_frame(:SETTINGS, payload: payload.to_slice)
        peer.next_frame(:SETTINGS)
      end
      peer.request

      first = peer.next_frame(:HEADERS).payload
      assert_equal Bytes[0x20, 0x3f, 0x61], first[0, 3]
      decoder = HTTP2::HPACK::Decoder.new(128)
      assert_equal "200", decoder.decode(first)[":status"]

      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS), 3, peer.request_headers)
      second = peer.next_frame(:HEADERS)
      assert_equal 3, second.stream
      refute_equal 0x20, second.payload[0] & 0xe0
      assert_equal "200", decoder.decode(second.payload)[":status"]
    end
  end

  def test_section_4_3_1_local_reduction_waits_for_acknowledgement
    skip "Internal connection behavior; pending wire-level coverage"

    connection = decoder_connection(Bytes[0x88], Bytes[0x20, 0x88])
    connection.local_settings.header_table_size = 0
    connection.write_settings
    assert_equal "200", connection.receive.not_nil!.stream.headers[":status"]
    connection.receive # SETTINGS acknowledgement
    assert_equal "200", connection.receive.not_nil!.stream.headers[":status"]
  end

  def test_section_4_3_1_acknowledged_reduction_requires_update
    skip "Internal connection behavior; pending wire-level coverage"

    [Bytes[0x88], Bytes[0x3f, 0x61, 0x88]].each do |payload|
      connection = decoder_connection(Bytes[0x88], payload)
      connection.local_settings.header_table_size = 0
      connection.write_settings
      connection.receive
      connection.receive
      error = assert_raises(HTTP2::Error) { connection.receive }
      assert_equal HTTP2::Error::Code::COMPRESSION_ERROR, error.code
    end
  end

  def test_section_4_3_1_acknowledgements_apply_settings_in_order
    skip "Internal connection behavior; pending wire-level coverage"

    input = IO::Memory.new
    write_frame(input, HTTP2::Frame::Type::SETTINGS, HTTP2::Frame::Flags::END_STREAM, 0)
    write_frame(input, HTTP2::Frame::Type::HEADERS, HTTP2::Frame::Flags::END_HEADERS, 2, Bytes[0x20, 0x88])
    write_frame(input, HTTP2::Frame::Type::SETTINGS, HTTP2::Frame::Flags::END_STREAM, 0)
    write_frame(input, HTTP2::Frame::Type::HEADERS, HTTP2::Frame::Flags::END_HEADERS, 4, Bytes[0x3f, 0x61, 0x89])
    input.rewind

    connection = HTTP2::Connection.new(IO::Stapled.new(input, IO::Memory.new), :client)
    connection.local_settings.header_table_size = 0
    connection.write_settings
    connection.local_settings.header_table_size = 128
    connection.send_settings
    connection.local_settings.header_table_size = 0

    connection.receive
    assert_equal "200", connection.receive.not_nil!.stream.headers[":status"]
    connection.receive
    assert_equal "204", connection.receive.not_nil!.stream.headers[":status"]
  end

  def test_section_4_3_1_unchanged_settings_do_not_advance_table_changes
    skip "Internal connection behavior; pending wire-level coverage"

    input = IO::Memory.new
    2.times { write_frame(input, HTTP2::Frame::Type::SETTINGS, HTTP2::Frame::Flags::END_STREAM, 0) }
    write_frame(input, HTTP2::Frame::Type::HEADERS, HTTP2::Frame::Flags::END_HEADERS, 2, Bytes[0x88])
    write_frame(input, HTTP2::Frame::Type::SETTINGS, HTTP2::Frame::Flags::END_STREAM, 0)
    write_frame(input, HTTP2::Frame::Type::HEADERS, HTTP2::Frame::Flags::END_HEADERS, 4, Bytes[0x20, 0x89])
    input.rewind

    connection = HTTP2::Connection.new(IO::Stapled.new(input, IO::Memory.new), :client)
    connection.write_settings
    connection.send_settings
    connection.local_settings.header_table_size = 0
    connection.send_settings
    connection.send_settings

    connection.receive
    connection.receive
    assert_equal "200", connection.receive.not_nil!.stream.headers[":status"]
    connection.receive
    assert_equal "204", connection.receive.not_nil!.stream.headers[":status"]
  end

  def test_section_4_3_1_request_encoder_does_not_wait_for_settings_ack
    skip "Internal connection behavior; pending wire-level coverage"

    input = IO::Memory.new
    write_frame(input, HTTP2::Frame::Type::SETTINGS, HTTP2::Frame::Flags::None, 0, Bytes[0, 1, 0, 0, 0, 0])
    input.rewind

    output = IO::Memory.new
    connection = HTTP2::Connection.new(IO::Stapled.new(input, output), :client)
    connection.write_settings
    connection.receive

    stream = connection.streams.create
    stream.send_headers(HTTP::Headers{":method" => "GET", ":scheme" => "http", ":path" => "/"})

    output.rewind
    peer = Peer.new(output)
    assert_equal HTTP2::Frame::Type::SETTINGS, peer.read_frame.type
    assert_equal 1, peer.read_frame.flags
    payload = peer.read_frame.payload
    assert_equal 0x20, payload[0]
    assert_equal "GET", HTTP2::HPACK::Decoder.new(0).decode(payload)[":method"]
  end

  private def decoder_connection(before_ack, after_ack)
    input = IO::Memory.new
    write_frame(input, HTTP2::Frame::Type::HEADERS, HTTP2::Frame::Flags::END_HEADERS, 2, before_ack)
    write_frame(input, HTTP2::Frame::Type::SETTINGS, HTTP2::Frame::Flags::END_STREAM, 0)
    write_frame(input, HTTP2::Frame::Type::HEADERS, HTTP2::Frame::Flags::END_HEADERS, 4, after_ack)
    input.rewind

    HTTP2::Connection.new(IO::Stapled.new(input, IO::Memory.new), :client)
  end
end
