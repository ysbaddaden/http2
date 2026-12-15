require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec generic/3.3, 3.4, 3.5, and 3.8; see LICENSE.h2spec.
class H2GenericControlTest < Minitest::Test
  include H2Conformance

  def test_generic_3_3_1_minimum_weight
    assert_priority(1_u32, Bytes[0, 0, 0, 0, 0])
  end

  def test_generic_3_3_2_maximum_weight
    assert_priority(1_u32, Bytes[0, 0, 0, 0, 255])
  end

  def test_generic_3_3_3_dependency
    assert_priority(3_u32, Bytes[0, 0, 0, 1, 0])
  end

  def test_generic_3_3_4_exclusive
    assert_priority(1_u32, Bytes[128, 0, 0, 0, 0])
  end

  def test_generic_3_3_5_idle_higher_stream
    assert_priority(3_u32, Bytes[0, 0, 0, 0, 255])
  end

  def test_generic_3_4_1_reset
    with_peer do |peer|
      peer.request(end_stream: false)
      peer.send_frame(:RST_STREAM, stream: 1, payload: Bytes[0, 0, 0, 8])
      assert_ping_or_close(peer)
    end
  end

  def test_generic_3_5_1_settings
    with_peer do |peer|
      peer.send_frame(:SETTINGS, payload: Bytes[
        0, 1, 0, 0, 16, 0, 0, 2, 0, 0, 0, 1,
        0, 3, 0, 0, 0, 100, 0, 4, 0, 0, 255, 255,
        0, 5, 0, 0, 64, 0, 0, 6, 0, 0, 0, 100,
      ])
      frame = peer.next_frame(:SETTINGS)
      assert_equal 1, frame.flags
      assert frame.payload.empty?
    end
  end

  def test_generic_3_8_1_goaway
    with_peer do |peer|
      payload = IO::Memory.new
      payload.write(Bytes.new(8))
      payload << "h2spec"
      peer.send_frame(:GOAWAY, payload: payload.to_slice)
      assert_ping_or_close(peer)
    end
  end

  private def assert_priority(stream, payload)
    with_peer do |peer|
      peer.send_frame(:PRIORITY, stream: stream, payload: payload)
      peer.request
      assert_equal 1, peer.next_frame(:HEADERS).stream
    end
  end

  private def assert_ping_or_close(peer)
    data = "h2spec\0\0".to_slice
    peer.send_frame(:PING, payload: data)
    frame = peer.next_frame(:PING)
    assert_equal 1, frame.flags
    assert_equal data, frame.payload
  rescue IO::EOFError
    # Upstream accepts either PING acknowledgement or connection closure.
  end
end
