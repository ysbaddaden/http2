require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/3.5/1; see LICENSE.h2spec.
class H2PrefaceTest < Minitest::Test
  include H2Conformance

  def test_http2_3_5_1_server_preface
    with_peer(handshake: false) do |peer|
      peer.send_preface
      peer.send_frame(:SETTINGS, payload: Bytes[0, 4, 0, 0, 255, 255])
      frame = peer.read_frame
      assert_equal HTTP2::Frame::Type::SETTINGS, frame.type
      assert_equal 0, frame.flags & HTTP2::Frame::Flags::END_STREAM.value
      assert_equal 0, frame.stream
    end
  end

  def test_http2_3_5_2_invalid_preface
    with_peer(handshake: false, tls: true) do |peer|
      peer.send_raw("INVALID CONNECTION PREFACE\r\n\r\n".to_slice)
      assert_connection_error(peer, :PROTOCOL_ERROR)
    end
  end
end
