require "sync/mutex"
require "http/client"
require "../http1"
require "../connection"

class HTTP::Client
  class Response
    protected def initialize(status : Int32, @headers : HTTP::Headers, @version : String)
      @status = HTTP::Status.new(status)
    end

    protected def body_io=(@body_io)
    end

    protected def body=(@body)
    end
  end

  # getter? closed = Atomic(Bool).new(false)

  # TODO: max_concurrent_streams to configure SETTINGS_MAX_CONCURRENT_STREAMS
  # TODO: max_header_list_size to configure SETTINGS_MAX_HEADER_LIST_SIZE

  enum Protocol : Int8
    # HTTP/1.1
    H1

    # HTTP/2.0
    H2

    # HTTP/1.1 upgrade to HTTP/2.0
    H2c
  end

  @oneshot : Bool = false
  @protocol : Protocol = :h2c
  @mutex = Sync::Mutex.new
  @connection : HTTP1::Connection | HTTP2::Connection | Nil

  def self.new(uri : URI, tls : TLSContext = nil, protocol : Protocol = :h2c, oneshot : Bool = false)
    tls = tls_flag(uri, tls)
    host = validate_host(uri)
    new(host, uri.port, tls, protocol, oneshot)
  end

  def self.new(uri : URI, tls : TLSContext = nil, protocol : Protocol = :h2c, oneshot : Bool = false, &)
    client = new(uri, tls, protocol, oneshot)
    begin
      yield client
    ensure
      client.close
    end
  end

  def self.new(host : String, port = nil, tls : TLSContext = nil, protocol : Protocol = :h2c, oneshot : Bool = false, &)
    client = new(host, port, tls, protocol, oneshot)
    begin
      yield client
    ensure
      client.close
    end
  end

  # Identical to the original constructor with the addition of the *protocol*
  # argument that can be `h1` for HTTP/1.1, `h2` for HTTP/2 or `h2c` for HTTP/1
  # upgrade to HTTP/2 (no TLS) or HTTP/2 protocol negotiation (TLS).
  #
  # WARNING: There is no auto-retry on stale connections.
  def initialize(host : String, port = nil, tls : TLSContext = nil, @protocol : Protocol = :h2c, @oneshot : Bool = false)
    previous_def(host, port, tls)

    {% unless flag?(:without_openssl) %}
      if (tls = @tls) && (@protocol.h2? || @protocol.h2c?)
        tls.alpn_protocol = "h2"
      end
    {% end %}
  end

  def initialize(@io : IO, @host = "", @port = 80, @protocol : Protocol = :h1, @oneshot = false)
    @reconnect = false
  end

  private def set_defaults(request, decompress)
    request.headers["user-agent"] ||= "Crystal"
    request.headers["accept-encoding"] = "gzip, deflate" if decompress
  end

  private def exec_internal(request)
    decompress = implicit_compression?(request)
    set_defaults(request, decompress)
    run_before_request_callbacks(request)

    case connection = self.connection
    in HTTP2::Connection
      http2_request(connection, request) do |stream, response|
        unless request.ignore_body?
          response.body = http_body(stream.data, response.headers, decompress).try(&.gets_to_end)
        end
        response
      end
    in HTTP1::Connection
      http1_request(connection, request) do |response|
        unless request.ignore_body?
          content = http1_content(connection, response)
          response.body = http_body(content, response.headers, decompress).try(&.gets_to_end)
        end
        response
      end
    end
  end

  private def exec_internal(request, &block : Response -> T) : T forall T
    decompress = implicit_compression?(request)
    set_defaults(request, decompress)
    run_before_request_callbacks(request)

    case connection = self.connection
    in HTTP2::Connection
      http2_request(connection, request) do |stream, response|
        unless request.ignore_body?
          response.body_io = http_body(stream.data, response.headers, decompress)
        end
        yield response
      end
    in HTTP1::Connection
      http1_request(connection, request) do |response|
        unless request.ignore_body?
          content = http1_content(connection, response)
          response.body_io = http_body(content, response.headers, decompress)
        end
        yield response
      end
    end
  end

  private def http2_request(connection, request, &)
    stream = connection.streams.create

    begin
      # send request
      headers = request.headers
      headers[":method"] = request.method
      headers[":path"] = request.resource
      headers[":scheme"] = @tls ? "https" : "http"
      headers[":authority"] ||= host_header
      stream.send_headers(headers)

      # wait for response, synchronize with #http2_receive_frames
      @mutex.synchronize do
        if connection.closed?
          raise "HTTP2 connection has been closed"
        end
        http2_requests[stream.id] = Fiber.current
      end
      Fiber.suspend

      if connection.closed?
        raise "HTTP2 connection has been closed"
      end

      # handle response
      status = stream.headers[":status"].to_i
      yield stream, HTTP::Client::Response.new(status, stream.headers, "HTTP/2.0")
    ensure
      if stream.active?
        stream.send_rst_stream(HTTP2::Error::Code::NO_ERROR)
      end
    end
  end

  private def http2_requests
    @http2_requests ||= Hash(Int32, Fiber).new
  end

  private def http1_request(connection, request, &)
    exception = nil
    response = nil

    @mutex.synchronize do
      # send request
      headers = request.headers
      headers["host"] ||= host_header
      headers["connection"] ||= "close" if @oneshot

      connection.write_request_line(request.method, request.path)
      connection.write_fields(headers)
      connection.flush

      # read response
      if status_line = connection.read_status_line(skip_reason: true)
        version, status, _ = status_line

        if connection.read_fields(headers = HTTP::Headers.new).nil?
          response = HTTP::Client::Response.new(status, headers, version)
          return yield response
        end
      end

      # protocol error
      exception = IO::Error.new("Invalid HTTP response")
    rescue ex
      exception = ex
    ensure
      close if exception || (response && !response.keep_alive?)
    end

    raise exception.not_nil!
  end

  private def http1_content(connection, response)
    mandatory = Response.mandatory_body?(response.status)

    connection.content(response.headers, mandatory) do |error|
      raise "Invalid HTTP request body"
    end
  end

  private def http_body(io, headers, decompress)
    if io
      io = http_content_encoding(io, headers) if decompress
      http_content_type_charset(io, headers)
    end
  end

  private def http_content_encoding(io, headers)
    return io unless encoding = headers["content-encoding"]?

    {% unless flag?(:without_zlib) %}
      # TODO: shall we compare case insensitively?
      case encoding
      when "gzip", "x-gzip"
        headers.delete("content-encoding")
        headers.delete("content-length")
        return Compress::Gzip::Reader.new(io, sync_close: true)
      when "deflate"
        headers.delete("content-encoding")
        headers.delete("content-length")
        return Compress::Zlib::Reader.new(io, sync_close: true)
      end
    {% end %}

    raise "Unsupported HTTP content-encoding"
  end

  private def http_content_type_charset(io, headers)
    content_type = headers["content-type"]?
    return io unless content_type

    mime_type = MIME::MediaType.parse?(content_type)
    return io unless mime_type

    charset = mime_type["charset"]?
    return io if !charset || charset == "utf-8"

    io.set_encoding(charset, invalid: :skip)
    io
  end

  def close : Nil
    close_impl
  end

  private def close_impl(connection = @connection, error = nil)
    begin
      connection.try(&.close(error))
      @connection = nil
    ensure
      @io.try(&.close)
      @io = nil
    end
  rescue IO::Error
  end

  def closed? : Bool
    @connection.try(&.closed?) || false
  end

  private def connection : HTTP1::Connection | HTTP2::Connection
    @connection ||= connect(io)
  end

  @[NoInline]
  private def connect(io)
    case @protocol
    in .h2?
      http2_connect(io)
    in .h2c?, .h1?
      HTTP1::Connection.new(io)
    end
  end

  private def http2_connect(io) : HTTP2::Connection
    connection = HTTP2::Connection.new(io, HTTP2::Connection::Type::CLIENT)
    connection.write_client_preface
    connection.write_settings

    frame = connection.receive
    unless frame.try(&.type) == HTTP2::Frame::Type::SETTINGS
      raise HTTP2::Error.protocol_error("Expected SETTINGS frame")
    end

    # receive frames and dispatch to pending requests
    spawn(name: "http2-connection") { http2_receive_frames(connection) }

    connection
  rescue error : HTTP2::Error
    close_impl(connection, error)
    raise error
  end

  private def http2_receive_frames(connection)
    while true
      unless frame = connection.receive
        next # skip unknown frames
      end

      case frame.type
      when HTTP2::Frame::Type::HEADERS
        @mutex.synchronize do
          if fiber = @http2_requests.try(&.delete(frame.stream.id))
            fiber.enqueue
          else
            # TODO: received response headers for unknown request
          end
        end
      when HTTP2::Frame::Type::PUSH_PROMISE
        # server-push is unsupported (optional, legacy)
        frame.stream.send_rst_stream(HTTP2::Error::Code::NO_ERROR)
      when HTTP2::Frame::Type::GOAWAY
        return
      end
    end
  rescue ex : HTTP2::Error
    HTTP2::Log.trace { "; #{ex.class.name}: #{ex.message}" }
    connection.close(ex)
  rescue ex : IO::Error
    HTTP2::Log.trace { "; #{ex.class.name}: #{ex.message}" }
  ensure
    connection.close rescue nil

    # wake any pending request
    @mutex.synchronize do
      @http2_requests.try(&.each { |_, fiber| fiber.enqueue })
    end
  end

  private def io
    if io = @io
      return io
    end

    io = previous_def

    {% unless flag?(:without_openssl) %}
      if @tls && io.is_a?(OpenSSL::SSL::Socket::Client)
        @protocol = io.alpn_protocol == "h2" ? Protocol::H2 : Protocol::H1
      end
    {% end %}

    io
  end

  # the following methods merely add the `protocol` argument

  {% for method in %w(get post put head delete patch options) %}
    def self.{{method.id}}(url : String | URI, headers : HTTP::Headers? = nil, body : BodyType = nil, tls : TLSContext = nil, protocol : Protocol = :h2c) : HTTP::Client::Response
      exec {{method.upcase}}, url, headers, body, tls, protocol
    end

    def self.{{method.id}}(url : String | URI, headers : HTTP::Headers? = nil, body : BodyType = nil, tls : TLSContext = nil, protocol : Protocol = :h2c)
      exec {{method.upcase}}, url, headers, body, tls, protocol do |response|
        yield response
      end
    end

    def self.{{method.id}}(url, headers : HTTP::Headers? = nil, tls : TLSContext = nil, protocol : Protocol = :h2c, *, form : String | IO | Hash) : HTTP::Client::Response
      exec(url, tls, protocol) do |client, path|
        client.{{method.id}}(path, form: form, headers: headers)
      end
    end

    def self.{{method.id}}(url, headers : HTTP::Headers? = nil, tls : TLSContext = nil, protocol : Protocol = :h2c, *, form : String | IO | Hash)
      exec(url, tls, protocol) do |client, path|
        client.{{method.id}}(path, form: form, headers: headers) do |response|
          yield response
        end
      end
    end
  {% end %}

  # TODO: pass the oneshot information to the instance that can then optimize
  # for each protocol (e.g. do not spawn a fiber for H2), instead of always
  # pre-injecting the `connection` header which is an invalid H2 header.

  def self.exec(method : String, url : String | URI, headers : HTTP::Headers? = nil, body : BodyType = nil, tls : TLSContext = nil, protocol : Protocol = :h2c) : HTTP::Client::Response
    exec(url, tls, protocol) do |client, path|
      client.exec method, path, headers, body
    end
  end

  def self.exec(method, url : String | URI, headers : HTTP::Headers? = nil, body : BodyType = nil, tls : TLSContext = nil, protocol : Protocol = :h2c, &)
    exec(url, tls, protocol) do |client, path|
      client.exec(method, path, headers, body) do |response|
        yield response
      end
    end
  end

  private def self.exec(string : String, tls : TLSContext = nil, protocol : Protocol = :h2c, &)
    uri = URI.parse(string)

    unless uri.scheme && uri.host
      # Assume http if no scheme and host are specified
      uri = URI.parse("http://#{string}")
    end

    exec(uri, tls, protocol) do |client, path|
      yield client, path
    end
  end

  private def self.exec(uri : URI, tls : TLSContext = nil, protocol : Protocol = :h2c, &)
    tls = tls_flag(uri, tls)
    host = validate_host(uri)

    port = uri.port
    path = uri.request_target
    user = uri.user
    password = uri.password

    new(host, port, tls, protocol, oneshot: true) do |client|
      if user && password
        client.basic_auth(user, password)
      end
      yield client, path
    end
  end
end
