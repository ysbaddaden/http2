require "../test_helper"
require "../support/h2_peer"

# Legacy RFC 7540 semantics, deprecated by RFC 9113 section 5.3.2.
# Ported from h2spec http2/5.3.1; see LICENSE.h2spec.
class H2PriorityTest < Minitest::Test
  include H2Conformance

  def test_http2_5_3_1_1_headers_depend_on_self
    with_peer do |peer|
      payload = IO::Memory.new
      payload.write(Bytes[0, 0, 0, 1, 255])
      payload.write(peer.request_headers)
      peer.send_frame(:HEADERS, (HTTP2::Frame::Flags::END_STREAM | HTTP2::Frame::Flags::END_HEADERS | HTTP2::Frame::Flags::PRIORITY), 1, payload.to_slice)
      assert_stream_error(peer, :PROTOCOL_ERROR)
    end
  end

  def test_http2_5_3_1_2_priority_depends_on_self
    with_peer do |peer|
      peer.send_frame(:PRIORITY, stream: 1, payload: Bytes[0, 0, 0, 1, 255])
      assert_stream_error(peer, :PROTOCOL_ERROR)
    end
  end
end
