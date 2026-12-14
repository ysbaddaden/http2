require "../test_helper"
require "../support/h2_peer"

# Ported from h2spec http2/3.5/1; see LICENSE.h2spec.
class H2PrefaceTest < Minitest::Test
  include H2Conformance

  def test_http2_3_5_1_server_preface
    with_peer(handshake: false) do |peer|
      peer.send_preface
      peer.send_frame(4_u8, payload: Bytes[0, 4, 0, 0, 255, 255])
      frame = peer.read_frame
      assert_equal 4, frame.type
      assert_equal 0, frame.flags & 1
      assert_equal 0, frame.stream
    end
  end
end
