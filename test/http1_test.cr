require "./test_helper"
require "../src/http1"
require "compress/gzip"

class HTTP1::ConnectionTest < Minitest::Test
  private class UnbufferedInput < IO::Memory
    def peek : Bytes?
      # Disable peeking to exercise the fallback reader.
    end
  end

  def test_read_request_line
    %w[DELETE HEAD GET OPTIONS PATCH POST PUT TRACE xyz x X!SYMBOL].each do |method|
      %w[HTTP/1.0 HTTP/1.1].each do |version|
        c = connection("#{method} / #{version}\r\n")
        assert_equal({method, "/"}, c.read_request_line)
        assert_equal version, c.version

        c = connection("#{method} /path/to/somewhere?with=value%20and%20data #{version}\r\n")
        assert_equal({method, "/path/to/somewhere?with=value%20and%20data"}, c.read_request_line)
        assert_equal version, c.version

        c = connection("#{method} * #{version}\r\n")
        assert_equal({method, "*"}, c.read_request_line)
        assert_equal version, c.version

        # INVALID: no CR before LF
        c = connection("#{method} / #{version}\n")
        assert_equal HTTP::Status::BAD_REQUEST, c.read_request_line
      end

      # request-target can be an URI (for example proxy intermediary)
      c = connection("#{method} http://host/path HTTP/1.1\r\n")
      assert_equal({"#{method}", "http://host/path"}, c.read_request_line)
      assert_equal "HTTP/1.1", c.version

      c = connection("#{method} http://host.domain:8080/path HTTP/1.1\r\n")
      assert_equal({"#{method}", "http://host.domain:8080/path"}, c.read_request_line)
      assert_equal "HTTP/1.1", c.version
    end

    method = "!#$%&'*+-.^_`|~0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
    c = connection("#{method} / HTTP/1.1\r\n")
    assert_equal({method, "/"}, c.read_request_line)
    assert_equal "HTTP/1.1", c.version

    c = connection("CONNECT host.domain:1234 HTTP/1.1\r\n")
    assert_equal({"CONNECT", "host.domain:1234"}, c.read_request_line)
    assert_equal "HTTP/1.1", c.version

    # HTTP/2.0
    c = connection("PRI * HTTP/2.0\r\n")
    assert_equal({"PRI", "*"}, c.read_request_line)
    assert_equal "HTTP/2.0", c.version

    # limited request max line size
    path = "/" + "a" * (8192 - 15)
    c = connection("GET #{path} HTTP/1.1\r\n")
    assert_equal({"GET", path}, c.read_request_line)

    path = "/" + "a" * (8192 - 14)
    c = connection("GET #{path} HTTP/1.1\r\n")
    assert_equal(HTTP::Status::URI_TOO_LONG, c.read_request_line)

    path = "/" + "a" * (32 - 15)
    c = connection("GET #{path} HTTP/1.1\r\n")
    c.max_request_line_size = 32
    assert_equal({"GET", path}, c.read_request_line)

    path = "/" + "a" * (32 - 14)
    c = connection("GET #{path} HTTP/1.1\r\n")
    c.max_request_line_size = 32
    assert_equal(HTTP::Status::URI_TOO_LONG, c.read_request_line)

    # EOF
    c = connection("")
    assert_nil c.read_request_line

    # INVALID: invalid character in method
    c = connection("GE<T / HTTP/1.1\r\n")
    assert_equal(HTTP::Status::BAD_REQUEST, c.read_request_line)

    # INVALID: no whitespace in request-path
    c = connection("GET /path with spaces HTTP/1.1\r\n")
    assert_equal HTTP::Status::BAD_REQUEST, c.read_request_line

    # INVALID: invalid characters in request-path
    c = connection("GET /path<value> HTTP/1.1\r\n")
    assert_equal HTTP::Status::BAD_REQUEST, c.read_request_line

    # INVALID: missing request-target and HTTP-version
    c = connection("GET\r\n")
    assert_equal(HTTP::Status::BAD_REQUEST, c.read_request_line)

    # INVALID: empty method
    c = connection(" / HTTP/1.1\r\n")
    assert_equal(HTTP::Status::BAD_REQUEST, c.read_request_line)

    # INVALID: empty request-target
    c = connection("GET  HTTP/1.1\r\n")
    assert_equal(HTTP::Status::BAD_REQUEST, c.read_request_line)

    # INVALID: missing HTTP-version
    c = connection("GET / \r\n")
    assert_equal(HTTP::Status::BAD_REQUEST, c.read_request_line)

    # INVALID: invalid HTTP-version
    c = connection("GET / HTTP/3.0\r\n")
    assert_equal(HTTP::Status::HTTP_VERSION_NOT_SUPPORTED, c.read_request_line)
  end

  def test_line_terminators
    [IO::Memory, UnbufferedInput].each do |input|
      c = HTTP1::Connection.new(input.new("GET / HTTP/1.1\r\n"))
      c.max_request_line_size = 15
      assert_equal({"GET", "/"}, c.read_request_line)

      c = HTTP1::Connection.new(input.new("GET / HTTP/1.1\r\n"))
      c.max_request_line_size = 14
      assert_equal HTTP::Status::URI_TOO_LONG, c.read_request_line

      [false, true].each do |allow_lone_lf|
        [
          "\r\n",
          "\n",
          "",
          "\r",
          "\rX\r\n",
          "\rX\n",
          "\r\r\n",
        ].each do |ending|
          valid = ending == "\r\n" || (allow_lone_lf && ending == "\n")

          c = HTTP1::Connection.new(input.new("GET / HTTP/1.1#{ending}"))
          c.allow_lone_lf = allow_lone_lf
          assert_equal(valid ? {"GET", "/"} : HTTP::Status::BAD_REQUEST, c.read_request_line)

          c = HTTP1::Connection.new(input.new("HTTP/1.1 200 OK#{ending}"))
          c.allow_lone_lf = allow_lone_lf
          assert_equal(valid ? {"HTTP/1.1", 200, "OK"} : nil, c.read_status_line)

          c = HTTP1::Connection.new(input.new("name: value#{ending}#{ending}"))
          c.allow_lone_lf = allow_lone_lf
          assert_equal(valid ? nil : HTTP::Status::BAD_REQUEST, c.read_fields(HTTP::Headers.new))

          c = HTTP1::Connection.new(input.new("1#{ending}"))
          c.allow_lone_lf = allow_lone_lf
          assert_equal(ending == "\r\n" ? 1 : nil, c.read_chunk_line)
        end
      end
    end
  end

  def test_lone_cr_in_lines
    [IO::Memory, UnbufferedInput].each do |input|
      [false, true].each do |allow_lone_lf|
        [
          "\r\n",
          "\n",
        ].each do |ending|
          c = HTTP1::Connection.new(input.new("GET /bad\rpath HTTP/1.1#{ending}"))
          c.allow_lone_lf = allow_lone_lf
          assert_equal HTTP::Status::BAD_REQUEST, c.read_request_line

          c = HTTP1::Connection.new(input.new("HTTP/1.1 200 bad\rreason#{ending}"))
          c.allow_lone_lf = allow_lone_lf
          assert_nil c.read_status_line

          c = HTTP1::Connection.new(input.new("name: bad\rvalue#{ending}"))
          c.allow_lone_lf = allow_lone_lf
          assert_equal HTTP::Status::BAD_REQUEST, c.read_fields(HTTP::Headers.new)
        end
      end
    end
  end

  def test_read_status_line
    c = connection("HTTP/1.0 200 OK\r\n")
    assert_equal({"HTTP/1.0", 200, "OK"}, c.read_status_line)

    c = connection("HTTP/1.0 200 OK\r\n")
    assert_equal({"HTTP/1.0", 200, ""}, c.read_status_line(skip_reason: true))

    # status
    100.upto(999) do |i|
      c = connection("HTTP/1.0 #{i} \r\n")
      assert_equal({"HTTP/1.0", i, ""}, c.read_status_line)
    end

    # reason-phrase is optional
    c = connection("HTTP/1.0 200 \r\n")
    assert_equal({"HTTP/1.0", 200, ""}, c.read_status_line)

    # skip trailing OWS after reason-phrase
    c = connection("HTTP/1.0 200 OK \t \r\n")
    assert_equal({"HTTP/1.0", 200, "OK"}, c.read_status_line)

    # limited status max line size
    reason = "a" * (4096 - 14)
    c = connection("HTTP/1.1 200 #{reason}\r\n")
    assert_equal({"HTTP/1.1", 200, reason}, c.read_status_line)

    c = connection("HTTP/1.1 200 #{reason}a\r\n")
    assert_nil c.read_status_line

    c = connection("HTTP/1.1 200 OK\r\n")
    c.max_status_line_size = 15
    assert_nil c.read_status_line

    # EOF
    c = connection("")
    assert_nil c.read_status_line

    # INVALID: invalid HTTP-version
    c = connection("HTTP/1 200 OK\r\n")
    assert_nil c.read_status_line

    c = connection("HTTP/2.0 200 OK\r\n")
    assert_nil c.read_status_line

    # INVALID: missing status
    c = connection("HTTP/1.0  OK\r\n")
    assert_nil c.read_status_line

    c = connection("HTTP/1.0\r\n")
    assert_nil c.read_status_line

    # INVALID: missing SP before status-code
    c = connection("HTTP/1.0200 OK\r\n")
    assert_nil c.read_status_line

    # INVALID: invalid status-code
    0.upto(99) do |i|
      c = connection("HTTP/1.0 #{i} \r\n")
      assert_nil c.read_status_line
    end
    c = connection("HTTP/1.0 1000 \r\n")
    assert_nil c.read_status_line

    # INVALID: missing SP before reason-phrase
    c = connection("HTTP/1.0 200OK\r\n")
    assert_nil c.read_status_line

    # INVALID: missing SP after status-code
    c = connection("HTTP/1.0 200\r\n")
    assert_nil c.read_status_line
  end

  def test_read_fields
    c = connection("\r\n")
    assert_nil c.read_fields(headers = HTTP::Headers.new)
    assert_empty headers

    c = connection("name:value\r\n\r\n")
    c.read_fields(headers = HTTP::Headers.new)
    assert_equal HTTP::Headers{"name" => "value"}, headers

    # field-name = token
    c = connection("some-name: value\r\n\r\n")
    c.read_fields(headers = HTTP::Headers.new)
    assert_equal HTTP::Headers{"some-name" => "value"}, headers

    name = "!#$%&'*+-.^_`|~0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
    value = "!\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~\x80\x81\x82\x83\x84\x85\x86\x87\x88\x89\x8A\x8B\x8C\x8D\x8E\x8F\x90\x91\x92\x93\x94\x95\x96\x97\x98\x99\x9A\x9B\x9C\x9D\x9E\x9F\xA0\xA1\xA2\xA3\xA4\xA5\xA6\xA7\xA8\xA9\xAA\xAB\xAC\xAD\xAE\xAF\xB0\xB1\xB2\xB3\xB4\xB5\xB6\xB7\xB8\xB9\xBA\xBB\xBC\xBD\xBE\xBF\xC0\xC1\xC2\xC3\xC4\xC5\xC6\xC7\xC8\xC9\xCA\xCB\xCC\xCD\xCE\xCF\xD0\xD1\xD2\xD3\xD4\xD5\xD6\xD7\xD8\xD9\xDA\xDB\xDC\xDD\xDE\xDF\xE0\xE1\xE2\xE3\xE4\xE5\xE6\xE7\xE8\xE9\xEA\xEB\xEC\xED\xEE\xEF\xF0\xF1\xF2\xF3\xF4\xF5\xF6\xF7\xF8\xF9\xFA\xFB\xFC\xFD\xFE\xFF"
    c = connection("#{name}: #{value}\r\n\r\n")
    assert_nil c.read_fields(headers = HTTP::Headers.new)
    assert_equal HTTP::Headers{name => value}, headers

    # OWS around value
    c = connection("name:  \tvalue   \t\r\n\r\n")
    c.read_fields(headers = HTTP::Headers.new)
    assert_equal HTTP::Headers{"name" => "value"}, headers

    # multiple fields
    fields = %w[
      accept-charset
      accept-encoding
      accept-language
      accept-ranges
      accept
      access-control-allow-origin
      age
      allow
      authorization
      cache-control
      content-disposition
      content-encoding
      content-language
      content-length
      content-location
      content-range
      content-type
      cookie
      date
      etag
      expect
      expires
      from
      host
      if-match
      if-modified-since
      if-none-match
      if-range
      if-unmodified-since
      last-modified
      link
      location
      max-forwards
      proxy-authenticate
      proxy-authorization
      range
      referer
      refresh
      retry-after
      server
      set-cookie
      strict-transport-security
      transfer-encoding
      user-agent
      vary
      via
      www-authenticate
    ].map { |name| "#{name}: value" }.join("\r\n")

    c = connection("#{fields}\r\n\r\n")
    c.read_fields(headers = HTTP::Headers.new)

    assert_equal HTTP::Headers{
      "accept-charset" => "value",
      "accept-encoding" => "value",
      "accept-language" => "value",
      "accept-ranges" => "value",
      "accept" => "value",
      "access-control-allow-origin" => "value",
      "age" => "value",
      "allow" => "value",
      "authorization" => "value",
      "cache-control" => "value",
      "content-disposition" => "value",
      "content-encoding" => "value",
      "content-language" => "value",
      "content-length" => "value",
      "content-location" => "value",
      "content-range" => "value",
      "content-type" => "value",
      "cookie" => "value",
      "date" => "value",
      "etag" => "value",
      "expect" => "value",
      "expires" => "value",
      "from" => "value",
      "host" => "value",
      "if-match" => "value",
      "if-modified-since" => "value",
      "if-none-match" => "value",
      "if-range" => "value",
      "if-unmodified-since" => "value",
      "last-modified" => "value",
      "link" => "value",
      "location" => "value",
      "max-forwards" => "value",
      "proxy-authenticate" => "value",
      "proxy-authorization" => "value",
      "range" => "value",
      "referer" => "value",
      "refresh" => "value",
      "retry-after" => "value",
      "server" => "value",
      "set-cookie" => "value",
      "strict-transport-security" => "value",
      "transfer-encoding" => "value",
      "user-agent" => "value",
      "vary" => "value",
      "via" => "value",
      "www-authenticate" => "value",
    }, headers

    # no fields
    c = connection("\r\n\r\n")
    assert_nil c.read_fields(headers = HTTP::Headers.new)
    assert_empty headers

    # INVALID
    [
      " ",
      "bad<name: value",
      "name: bad\x7fvalue",
      "badname",
      "badname : value",
      " badname: value",
      "bad name: value",
      "bad\nname: value",
      "bad\rname: value",
      "name: bad\nvalue",
      "name: bad\rvalue",
    ].each do |field|
      c = connection("#{field}\r\n\r\n")
      assert_equal HTTP::Status::BAD_REQUEST, c.read_fields(headers = HTTP::Headers.new),
        "expected '#{field.inspect}' to not parse"
      assert_empty headers
    end

    # invalid: EOF before final empty line
    c = connection("")
    assert_equal HTTP::Status::BAD_REQUEST, c.read_fields(HTTP::Headers.new)
    assert_empty headers

    c = connection("one: two\r\n")
    assert_equal HTTP::Status::BAD_REQUEST, c.read_fields(HTTP::Headers.new)
    assert_empty headers
  end

  def test_read_chunk_line
    assert_equal 0, connection("0\r\n").read_chunk_line
    assert_equal 0, connection("000\r\n").read_chunk_line
    assert_equal 0xa0, connection("A0\r\n").read_chunk_line
    assert_equal 0xab5, connection("aB5\r\n").read_chunk_line
    assert_equal 0xfa09450, connection("fa09450\r\n").read_chunk_line
    assert_equal 0x7fffffff, connection("7fffffff\r\n").read_chunk_line
    assert_equal 0x7fffffff, connection("7FFFFFFF\r\n").read_chunk_line

    # INVALID: missing size
    assert_nil connection("\r\n").read_chunk_line

    # INVALID: invalid size
    assert_nil connection("g\r\n").read_chunk_line
    assert_nil connection("G\r\n").read_chunk_line
    assert_nil connection("1fg\r\n").read_chunk_line

    # INVALID: integer overflow
    assert_nil connection("80000000\r\n").read_chunk_line
    assert_nil connection("80000001\r\n").read_chunk_line
    assert_nil connection("FFFFFFFF\r\n").read_chunk_line
  end

  def test_read_chunk_line_extensions
    token = %(0123456789abcdefghijklmnopqrstuvwxyz!#$%&'*+-.^_`|~)
    escapable = ['\t'] + (' '..'~').to_a + ((0x80.chr)..(0xff.chr)).to_a
    quotable = (escapable + ['!'] + ('#'..'[').to_a + (']'..'~').to_a).uniq
    quoted = quotable.map { |char| char.in?('"', '\\') ? "\\#{char}" : char }.join
    escaped = escapable.map { |char| "\\#{char}" }.join

    assert_chunk_line "1\r\n", 1, [] of {String, String?}
    assert_chunk_line "1;foo\r\n", 1, [{"foo", nil}]
    assert_chunk_line "1;foo;bar\r\n", 1, [{"foo", nil}, {"bar", nil}]
    assert_chunk_line %(5;0123456789abcdefghijklmnopqrstuvwxyz!#$%&'*+-.^_`|~\r\n), 5, [{token, nil}]
    assert_chunk_line "1 \t ;  \t\tfoo\r\n", 1, [{"foo", nil}]
    assert_chunk_line "1;foo=bar\r\n", 1, [{"foo", "bar"}]
    assert_chunk_line "1;foo \t =  \t\tbar\r\n", 1, [{"foo", "bar"}]
    assert_chunk_line "1;foo=bar;arg\r\n", 1, [{"foo", "bar"}, {"arg", nil}]
    assert_chunk_line "1;foo=bar\t ;\t arg\r\n", 1, [{"foo", "bar"}, {"arg", nil}]
    assert_chunk_line %(1;name=0123456789abcdefghijklmnopqrstuvwxyz!#$%&'*+-.^_`|~\r\n), 1, [{"name", token}]
    assert_chunk_line %(1;name \t =\t \t 0123456789abcdefghijklmnopqrstuvwxyz!#$%&'*+-.^_`|~\r\n), 1, [{"name", token}]
    assert_chunk_line %(1;quoted=""\r\n), 1, [{"quoted", ""}]
    assert_chunk_line %(1;quoted \t=\t ""\r\n), 1, [{"quoted", ""}]
    assert_chunk_line %(1;name="\\""\r\n), 1, [{"name", %q(\")}]
    assert_chunk_line %(1;name="#{quoted}"\r\n), 1, [{"name", quoted}]
    assert_chunk_line %(1;name="#{escaped}"\r\n), 1, [{"name", escaped}]

    assert_chunk_line %(a; flag; key = token; quoted="a; b\\"c\\\\d"; empty=""\t;\tmore=\tv\r\n),
      0xa, [{"flag", nil}, {"key", "token"}, {"quoted", %q(a; b\"c\\d)}, {"empty", ""}, {"more", "v"}]

    # INVALID
    refute_chunk_line "1\n"
    refute_chunk_line "1\r"
    refute_chunk_line "1\n\r\n"
    refute_chunk_line "1\r\r\n"
    refute_chunk_line "1 \r\n"
    refute_chunk_line "1\t\r\n"
    refute_chunk_line "1;\r\n"
    refute_chunk_line "1; \r\n"
    refute_chunk_line "1;\t\r\n"
    refute_chunk_line "1; =\r\n"
    refute_chunk_line "1;=\t\r\n"
    refute_chunk_line "1;=value\r\n"
    refute_chunk_line "1;key=\r\n"
    refute_chunk_line "1;key= \r\n"
    refute_chunk_line "1;key= \t\r\n"
    refute_chunk_line "1;key=value;\r\n"
    refute_chunk_line "1;key=value; \r\n"
    refute_chunk_line "1;key=value \r\n"
    refute_chunk_line "1;key=value\t\r\n"
    refute_chunk_line "1;key=val\nue\r\n"
    refute_chunk_line "1;key=val\rue\r\n"
    refute_chunk_line "1;key value\r\n"
    refute_chunk_line "1;key=two words\r\n"
    refute_chunk_line "1;key=\"unterminated\r\n"
    refute_chunk_line "1;key=\"value\"junk\r\n"
    refute_chunk_line "1;key=\"bad\u0001\"\r\n"
    refute_chunk_line "1;key=\"bad\\\u007f\"\r\n"
    refute_chunk_line "1;key=;foo\r\n"
  end

  def test_content
    headers = HTTP::Headers.new
    c = connection("")
    assert_nil c.content(headers, mandatory: false) { |status| flunk "Unexpected content error: #{status}" }

    assert_instance_of HTTP::UnknownLengthContent, content = c.content(headers, mandatory: true) { |status| flunk "Unexpected content error: #{status}" }
    assert_equal "", content.try(&.gets_to_end)
    refute c.faulty?
    refute content.@expects_continue if content

    headers = HTTP::Headers{"expect" => "100-continue"}
    c = connection("")
    assert_instance_of HTTP::UnknownLengthContent, content = c.content(headers, mandatory: true) { |status| flunk "Unexpected content error: #{status}" }
    assert content.@expects_continue if content

    headers = HTTP::Headers.new
    c = connection("12345")
    assert_instance_of HTTP::UnknownLengthContent, content = c.content(headers, mandatory: true) { |status| flunk "Unexpected content error: #{status}" }
    assert_equal "12345", content.try(&.gets_to_end)
    refute c.faulty?
  end

  def test_fixed_length_content
    headers = HTTP::Headers{"content-length" => "0"}
    c = connection("")
    assert_instance_of HTTP::FixedLengthContent, content = c.content(headers) { |status| flunk "Unexpected content error: #{status}" }
    assert_equal "", content.try(&.gets_to_end)
    refute c.faulty?

    headers = HTTP::Headers{"content-length" => "5"}
    c = connection("12345")
    assert_instance_of HTTP::FixedLengthContent, content = c.content(headers) { |status| flunk "Unexpected content error: #{status}" }
    assert_equal "12345", content.try(&.gets_to_end)
    refute c.faulty?

    ["", "+1", "-1", "+0", "-0", " 1", "1 ", "1\t", "1_0", "0x1", "d", "D", "1d", "1D", "1.0", "1,1", "١"].each do |value|
      status = nil
      c = connection("12345")
      assert_nil c.content(HTTP::Headers{"content-length" => value}) { |s| status = s; break }
      assert_equal HTTP::Status::BAD_REQUEST, status
      refute c.faulty?
    end
  end

  def test_chunked_content
    [
      "chunked",
      "Chunked",
      "ChUnKeD",
      "CHUNKED",
    ].each do |chunked|
      headers = HTTP::Headers{"transfer-encoding" => chunked}

      c = connection("0\r\n\r\n")
      assert_instance_of HTTP::ChunkedContent, content = c.content(headers) { |status| flunk "Unexpected content error: #{status}" }
      assert_equal "", content.try(&.gets_to_end)
      refute c.faulty?

      c = connection("5\r\n12345\r\n0\r\n\r\n")
      assert_instance_of HTTP::ChunkedContent, content = c.content(headers) { |status| flunk "Unexpected content error: #{status}" }
      assert_equal "12345", content.try(&.gets_to_end)
      refute c.faulty?

      c = connection("1\r\n.\r\n2\r\n..\r\n3\r\n...\r\n0\r\n\r\n")
      assert_instance_of HTTP::ChunkedContent, content = c.content(headers) { |status| flunk "Unexpected content error: #{status}" }
      assert_equal ".", content.try(&.gets(1))
      assert_equal "..", content.try(&.gets(2))
      assert_equal "...", content.try(&.gets(3))
      refute c.faulty?

      c = connection("1\r\n.\r\n2\r\n..\r\n3\r\n...\r\n0\r\n\r\n")
      assert_instance_of HTTP::ChunkedContent, content = c.content(headers) { |status| flunk "Unexpected content error: #{status}" }
      assert_equal "......", content.try(&.gets_to_end)
      refute c.faulty?
    end
  end

  def test_unsupported_transfer_encoding
    compressed = IO::Memory.new
    Compress::Gzip::Writer.open(compressed) { |gzip| gzip << "12345" }

    headers = HTTP::Headers{"transfer-encoding" => "gzip, chunked"}
    c = connection("#{compressed.size.to_s(16)}\r\n#{compressed}\r\n0\r\n\r\n")

    status = nil
    assert_nil c.content(headers) { |s| status = s; break }
    assert_equal HTTP::Status::NOT_IMPLEMENTED, status
  end

  # Conflicting framing is rejected and requires closing the connection.
  def test_conflicting_content_headers
    headers = HTTP::Headers{"content-length" => "0", "transfer-encoding" => "chunked"}
    c = connection("0\r\n\r\n")
    status = nil
    assert_nil c.content(headers) { |s| status = s; break }
    assert_equal HTTP::Status::BAD_REQUEST, status
    assert c.faulty?
  end

  def test_chunked_content_with_trailer_section
    headers = HTTP::Headers{"transfer-encoding" => "chunked"}
    c = connection("5\r\n12345\r\n0\r\nsome-name: value\r\n\r\n")

    content = c.content(headers) { |status| flunk "Unexpected content error: #{status}" }.as(HTTP::ChunkedContent)
    assert_nil content.trailers?

    assert_equal "12345", content.try(&.gets_to_end)
    assert_equal HTTP::Headers{"some-name" => "value"}, content.trailers?
  end

  def test_chunked_content_with_missing_chunk_terminator
    headers = HTTP::Headers{"transfer-encoding" => "chunked"}
    [
      "0\r\n",
      "0\r\nname: value\r\n"
    ].each do |input|
      c = connection(input)
      content = c.content(headers) { |status| flunk "Unexpected content error: #{status}" }
      assert_raises(IO::Error) { content.try(&.gets_to_end) }
    end
  end

  def test_http_upgrade
    c = HTTP1::Connection.new(io = IO::Memory.new)
    c.http_upgrade("h2c")
    assert_equal <<-HTTP, io.rewind.to_s
      HTTP/1.1 101 Switching Protocols\r
      Connection: Upgrade\r
      Upgrade: h2c\r
      \r\n
      HTTP
  end

  def test_write_request_line
    [
      {"GET", "/"},
      {"GET", "/?query=value&more"},
      {"PATH", "/path?query=value&more"},
      {"POST", "/path/to/somewhere"},
    ].each do |(method, path)|
      c = HTTP1::Connection.new(io = IO::Memory.new, "HTTP/1.0")
      c.write_request_line method, path
      assert_equal "#{method} #{path} HTTP/1.0\r\n", io.rewind.to_s

      c = HTTP1::Connection.new(io = IO::Memory.new, "HTTP/1.1")
      c.write_request_line method, path
      assert_equal "#{method} #{path} HTTP/1.1\r\n", io.rewind.to_s
    end
  end

  def test_write_status_line
    [
      {200, "OK"},
      {400, "Bad Request"},
      {500, "WhaTevER YoU WanT"},
      {"404", ""},
      {"200", nil},
    ].each do |(status, description)|
      c = HTTP1::Connection.new(io = IO::Memory.new, "HTTP/1.0")
      c.write_status_line status, description
      assert_equal "HTTP/1.0 #{status} #{description}\r\n", io.rewind.to_s

      c = HTTP1::Connection.new(io = IO::Memory.new, "HTTP/1.1")
      c.write_status_line status, description
      assert_equal "HTTP/1.1 #{status} #{description}\r\n", io.rewind.to_s
    end
  end

  def test_write_fields
    skip "todo"
  end

  def test_send_headers
    skip "todo"
  end

  def test_send_data
    skip "todo"
  end

  def test_flush
    skip "todo"
  end

  private def assert_chunk_line(input, size, extensions, file = __FILE__, line = __LINE__)
    assert_equal size, connection(input).read_chunk_line, file: file, line: line

    actual = [] of {String, String?}
    assert_equal size, connection(input).read_chunk_line { |name, value| actual << {name, value} }, file: file, line: line
    assert_equal extensions, actual, file: file, line: line
  end

  private def refute_chunk_line(input, file = __FILE__, line = __LINE__)
    assert_nil connection(input).read_chunk_line, file: file, line: line
    assert_nil connection(input).read_chunk_line { }, file: file, line: line
  end

  private def connection(data)
    HTTP1::Connection.new(IO::Memory.new(data))
  end
end
