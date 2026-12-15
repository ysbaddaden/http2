require "colorize"
require "sync/mutex"
require "./log"
require "./config"
require "./errors"
require "./frame"
require "./hpack"
require "./settings"
require "./streams"
require "./utils"

{% unless flag?(:without_openssl) %}
  require "./core_ext/openssl_ssl_socket"
{% end %}

module HTTP2
  DEFAULT_SETTINGS = Settings.new(
    max_concurrent_streams: 100,
    max_header_list_size: 16384,
  )

  class Connection
    enum Type
      CLIENT
      SERVER

      # Returns the remote endpoint type.
      def peer : self
        case self
        in CLIENT
          SERVER
        in SERVER
          CLIENT
        end
      end

      # Returns true if *stream_id* is initiated by this endpoint.
      def initiates?(stream_id : Int32) : Bool
        # RFC 9113 assigns odd stream IDs to client-initiated streams and even
        # stream IDs to server-initiated streams. This compares the stream ID's
        # oddness to whether this endpoint is the client; it does not rely on
        # enum numeric values.
        stream_id > 0 && stream_id.odd? == client?
      end
    end

    # ACK frame flag == END_STREAM...
    private ACK = Frame::Flags::END_STREAM

    # Local settings. You may tune local settings prior to establishing the
    # connection (prior to `#write_settings`) or later on, in which case you
    # must call `#send_settings` to report changes to the remote peer.
    getter local_settings : Settings

    # Settings of remote peer. Updated whenever a SETTINGS frame is received.
    getter remote_settings : Settings

    protected getter hpack_encoder : HPACK::Encoder
    protected getter hpack_decoder : HPACK::Decoder
    private getter io : IO
    getter streams : Streams

    def initialize(@io : IO, @type : Type)
      @local_settings = DEFAULT_SETTINGS.dup
      @remote_settings = Settings.new

      @mutex = uninitialized ReferenceStorage(Sync::Mutex)
      Sync::Mutex.unsafe_construct(pointerof(@mutex), Sync::Type::Unchecked)

      @closed = false

      @hpack_encoder = HPACK::Encoder.new(
        max_table_size: remote_settings.header_table_size,
        indexing: HPACK::Indexing::NONE,
        huffman: true
      )
      @hpack_decoder = HPACK::Decoder.new(
        max_table_size: local_settings.header_table_size,
      )

      @inbound_window_size = DEFAULT_INITIAL_WINDOW_SIZE
      @outbound_window_size = Atomic(Int32).new(DEFAULT_INITIAL_WINDOW_SIZE)

      # Holds @streams associated to the connection. Can be used to find an
      # existing stream or create a new stream —odd numbered for client requests,
      # even numbered for server pushed requests.
      @streams = uninitialized Streams
      @streams = Streams.new(self, @type)

      {% unless flag?(:without_openssl) %}
        install_tls_certificate_request_callback
      {% end %}
    end

    # Reads the expected `HTTP2::CLIENT_PREFACE` for a server context.
    #
    # You may set *truncated* to true if the request line was already read, for
    # example when trying to figure out whether the request was a HTTP/1 or
    # HTTP/2 direct request, where `"PRI * HTTP/2.0\r\n"` was already consumed.
    def read_client_preface(truncated = false) : Nil
      raise "can't read HTTP/2 client preface on a client connection" unless @type.server?
      if truncated
        buf1 = uninitialized UInt8[8]
        buffer = buf1.to_slice
        preface = CLIENT_PREFACE[-8, 8]
      else
        buf2 = uninitialized UInt8[24]
        buffer = buf2.to_slice
        preface = CLIENT_PREFACE
      end
      io.read_fully(buffer)
      unless String.new(buffer) == preface
        raise Error.protocol_error("PREFACE expected")
      end
    end

    # Writes the `HTTP2::CLIENT_PREFACE` to initialize an HTTP/2 client
    # connection.
    def write_client_preface : Nil
      raise "can't write HTTP/2 client preface on a server connection" unless @type.client?
      io << CLIENT_PREFACE
    end

    # Call in the main loop to receive individual frames.
    #
    # Most frames are already being taken care of, so only HEADERS, DATA or
    # PUSH_PROMISE frames should really be interesting. Other frames can be
    # ignored safely.
    #
    # Unknown frame types are reported with a raw `Frame#payload`, so a client
    # or server may handle them (e.g. custom extensions). They can be safely
    # ignored.
    def receive : Frame?
      check_tls_certificate_request!

      frame = read_frame_header

      if frame.type == Frame::Type::CONTINUATION
        raise Error.protocol_error("UNEXPECTED CONTINUATION frame")
      end

      stream = frame.stream
      stream.receiving(frame)

      case frame.type
      when Frame::Type::DATA
        raise Error.protocol_error if stream.id == 0
        read_data_frame(frame)

      when Frame::Type::HEADERS
        raise Error.protocol_error if stream.id == 0
        read_headers_frame(frame)

      when Frame::Type::PUSH_PROMISE
        raise Error.protocol_error if stream.id == 0
        read_push_promise_frame(frame)

      when Frame::Type::PRIORITY
        raise Error.protocol_error if stream.id == 0
        read_priority_frame(frame)

      when Frame::Type::RST_STREAM
        raise Error.protocol_error if stream.id == 0
        read_rst_stream_frame(frame)

      when Frame::Type::SETTINGS
        raise Error.protocol_error unless stream.id == 0
        read_settings_frame(frame)

      when Frame::Type::PING
        raise Error.protocol_error unless stream.id == 0
        read_ping_frame(frame)

      when Frame::Type::GOAWAY
        read_goaway_frame(frame)

      when Frame::Type::WINDOW_UPDATE
        read_window_update_frame(frame)

      else
        read_unsupported_frame(frame)
      end

      frame
    ensure
      check_tls_certificate_request!
    end

    # Reads padding information and yields the actual frame size without the
    # padding size. Eventually skips the padding.
    private def read_padded(frame, &)
      size = frame.size

      if frame.flags.padded?
        pad_size = read_byte
        size -= 1 + pad_size
      end

      raise Error.protocol_error("INVALID pad length") if size < 0

      yield size

      if pad_size
        io.skip(pad_size)
      end
    end

    private def read_frame_header
      buf = io.read_bytes(UInt32, IO::ByteFormat::BigEndian)
      size, type = (buf >> 8).to_i, buf & 0xff
      flags = Frame::Flags.new(read_byte)
      _, stream_id = read_stream_id

      if size > local_settings.max_frame_size
        raise Error.frame_size_error
      end

      frame_type = Frame::Type.new(type.to_i)
      unless frame_type.priority? || streams.valid?(stream_id)
        raise Error.protocol_error("INVALID stream_id ##{stream_id}")
      end

      stream = streams.find(stream_id, consume: !frame_type.priority?)
      frame = Frame.new(frame_type, stream, flags, size: size)

      Log.trace { "recv #{frame.debug(color: :light_cyan)}" }

      frame
    end

    private def read_data_frame(frame)
      stream = frame.stream

      read_padded(frame) do |size|
        consume_inbound_window_size(size)
        stream.data.copy_from(io, size)

        if frame.flags.end_stream?
          stream.data.close_write

          if content_length = stream.headers["content-length"]?
            unless content_length.to_i == stream.data.size
              # stream.send_rst_stream(Error::Code::PROTOCOL_ERROR)
              raise Error.protocol_error("MALFORMED data frame")
            end
          end
        end
      end
    end

    private def read_headers_frame(frame)
      stream = frame.stream

      read_padded(frame) do |size|
        if frame.flags.priority?
          exclusive, dep_stream_id = read_stream_id
          raise Error.protocol_error("INVALID stream dependency") if stream.id == dep_stream_id
          weight = read_byte.to_i32 + 1
          stream.priority = Priority.new(exclusive == 1, dep_stream_id, weight)
          Log.trace { "  #{stream.priority.debug}" }
          size -= 5
        end

        if stream.received_final_headers? && !frame.flags.end_stream?
          raise Error.protocol_error("INVALID trailer part")
        end

        begin
          read_headers_payload(frame, size) do |buffer|
            if stream.received_final_headers?
              decode_headers(buffer, trailers = HTTP::Headers.new)
              validate_headers(trailers, pseudo: nil)
              stream.trailers = trailers
            else
              stream.headers.clear
              decode_headers(buffer, stream.headers)
              if @type.server?
                validate_request_headers(stream.headers)
              else
                validate_response_headers(stream.headers)
              end
            end
          end
        rescue ex : HPACK::Error
          Log.trace { "HPACK::Error: #{ex.message}" }
          raise Error.compression_error
        end

        if frame.flags.end_stream?
          # https://tools.ietf.org/html/rfc7540#section-8.1
          # https://tools.ietf.org/html/rfc7230#section-4.1.2
          stream.data.close_write

          if content_length = stream.headers["content-length"]?
            unless content_length.to_i == stream.data.size
              # connection.send_rst_stream(Error::Code::PROTOCOL_ERROR)
              raise Error.protocol_error("MALFORMED data frame")
            end
          end
        end
      end
    end

    private def decode_headers(buffer, headers : HTTP::Headers)
      hpack_decoder.decode(buffer) do |name, value|
        # https://www.rfc-editor.org/info/rfc9113/#section-8.2.1
        if invalid_field_name?(name.to_slice) || invalid_field_value?(value.to_slice)
          raise Error.protocol_error("MALFORMED header")
        end
        headers.unsafe_add(name, value)
      end

      if limit = local_settings.max_header_list_size
        size = 0_u64
        headers.each do |name, values|
          values.each do |value|
            # https://www.rfc-editor.org/rfc/rfc9113.html#section-6.5.2
            size += name.bytesize.to_u64 + value.bytesize + 32
          end
        end
        if size > limit
          raise Error.enhance_your_calm("decoded headers exceed MAX_HEADER_LIST_SIZE")
        end
      end
    end

    private def invalid_field_name?(slice)
      slice += 1 if slice.first? == ':'.ord

      slice.empty? || slice.any? do |byte|
        byte == 0x3a ||
          0x00 <= byte <= 0x20 ||
          0x41 <= byte <= 0x5a ||
          byte >= 0x7f
      end
    end

    private def invalid_field_value?(slice)
      slice.any? { |byte| byte.in?(0x00, 0x0a, 0x0d) } ||
        slice.first?.in?(0x20, 0x09) ||
        slice.last?.in?(0x20, 0x09)
    end

    # https://www.rfc-editor.org/info/rfc9113/#section-8.3.1
    private def validate_request_headers(headers : HTTP::Headers) : Nil
      validate_headers(headers, REQUEST_PSEUDO_HEADERS)

      unless headers.get?(":method").try(&.size) == 1
        raise Error.protocol_error("INVALID :method pseudo-header")
      end

      unless headers[":method"] == "CONNECT"
        unless headers.get?(":scheme").try(&.size) == 1
          raise Error.protocol_error("INVALID :scheme pseudo-header")
        end

        paths = headers.get?(":path")
        unless paths.try(&.size) == 1 && !paths.try(&.first.empty?)
          raise Error.protocol_error("INVALID :path pseudo-header")
        end
      end

      authority = headers[":authority"]?
      hosts = headers.get?("host")
      return unless authority && hosts

      scheme = headers[":scheme"]?
      default_port = Utils.default_port_with_colon(headers[":scheme"]?)
      normalized_authority = Utils.normalize_authority(authority, default_port)

      hosts.each do |host|
        normalized_host = Utils.normalize_authority(host, default_port)

        unless Utils.case_insensitive_eq?(normalized_host, normalized_authority)
          raise Error.protocol_error("Host differs from :authority")
        end
      end
    end

    # https://www.rfc-editor.org/info/rfc9113/#section-8.3.2
    private def validate_response_headers(headers : HTTP::Headers) : Nil
      validate_headers(headers, RESPONSE_PSEUDO_HEADERS)
    end

    private def validate_headers(headers : HTTP::Headers, pseudo : Enumerable(String)?) : Nil
      regular = false

      headers.each_key do |name|
        special = name.starts_with?(':')

        # special colon (:) headers MUST come before the regular headers
        regular ||= !special

        if special && (regular || !pseudo.try(&.includes?(name)) || headers.get(name).size != 1)
          raise Error.protocol_error("MALFORMED #{name} header")
        end

        if name.in?("connection", "proxy-connection", "keep-alive", "transfer-encoding", "upgrade")
          raise Error.protocol_error("MALFORMED #{name} header")
        end

        if name == "te" && headers["te"] != "trailers"
          raise Error.protocol_error("MALFORMED #{name} header")
        end
      end
    end

    private def read_headers_payload(frame, size, &)
      stream = frame.stream

      # bound compressed input to limit memory while collecting CONTINUATION frames
      if (limit = local_settings.max_header_list_size) && size > limit
        raise Error.enhance_your_calm("compressed headers exceed MAX_HEADER_LIST_SIZE")
      end

      # fast-path: decode from payload (no CONTINUATION frame)
      if frame.flags.end_headers? && (payload = io.peek) && payload.size >= size
        # Decode before advancing the IO, which may invalidate the borrowed slice.
        yield payload[0, size]
        io.skip(size)
        return
      end

      # slow-path: buffer compressed headers
      pointer = GC.malloc_atomic(size).as(UInt8*)
      io.read_fully(pointer.to_slice(size))

      until frame.flags.end_headers?
        frame = read_frame_header

        unless frame.type == Frame::Type::CONTINUATION
          raise Error.protocol_error("EXPECTED continuation frame")
        end
        unless frame.stream == stream
          raise Error.protocol_error("EXPECTED continuation frame for stream ##{stream.id} not ##{frame.stream.id}")
        end

        if (limit = local_settings.max_header_list_size) && size.to_i64 + frame.size > limit
          raise Error.enhance_your_calm("compressed headers exceed MAX_HEADER_LIST_SIZE")
        end

        pointer = pointer.realloc(size + frame.size)
        io.read_fully((pointer + size).to_slice(frame.size))
        size += frame.size
      end

      yield pointer.to_slice(size)
    end

    private def read_push_promise_frame(frame)
      stream = frame.stream

      read_padded(frame) do |size|
        _, promised_stream_id = read_stream_id
        streams.find(promised_stream_id).receiving(frame)
        read_headers_payload(frame, size - 4) do |buffer|
          decode_headers(buffer, stream.headers)
        end
      end
    end

    private def read_priority_frame(frame)
      stream = frame.stream
      raise Error.frame_size_error unless frame.size == PRIORITY_FRAME_SIZE

      exclusive, dep_stream_id = read_stream_id
      raise Error.protocol_error("INVALID stream dependency") if stream.id == dep_stream_id

      weight = 1 + read_byte
      stream.priority = Priority.new(exclusive == 1, dep_stream_id, weight)

      Log.trace { "  #{stream.priority.debug}" }
    end

    private def read_rst_stream_frame(frame)
      raise Error.frame_size_error unless frame.size == RST_STREAM_FRAME_SIZE
      error_code = Error::Code.new(io.read_bytes(UInt32, IO::ByteFormat::BigEndian))
      frame.error = error_code
      Log.trace { "  code=#{error_code.to_s}" }
    end

    private def read_settings_frame(frame)
      raise Error.frame_size_error unless frame.size % 6 == 0
      return if frame.flags.ack?

      remote_settings.parse(io, frame.size // 6) do |id, value|
        Log.trace { "  #{id}=#{value}" }

        case id
        when Settings::Identifier::HEADER_TABLE_SIZE
          hpack_encoder.max_table_size = value > Int32::MAX ? Int32::MAX : value.to_i32!

        when Settings::Identifier::INITIAL_WINDOW_SIZE
          raise Error.flow_control_error if value > MAXIMUM_WINDOW_SIZE
          difference = value.to_i32 - remote_settings.initial_window_size

          # adjust windows size for all control-flow streams (doesn't affect
          # the connection window size):
          unless difference == 0
            streams.increment_outbound_window_size(difference)
          end
        end
      end

      # ACK reception of remote SETTINGS:
      send Frame.new(Frame::Type::SETTINGS, frame.stream, ACK)
    end

    private def read_ping_frame(frame)
      raise Error.frame_size_error unless frame.size == PING_FRAME_SIZE

      buffer = Bytes.new(8) # PING_FRAME_SIZE
      io.read_fully(buffer)

      if frame.flags.ack?
        # TODO: validate buffer == previously sent PING value
      else
        send Frame.new(Frame::Type::PING, frame.stream, ACK, buffer)
      end
    end

    private def read_goaway_frame(frame)
      _, last_stream_id = read_stream_id
      error_code = Error::Code.new(io.read_bytes(UInt32, IO::ByteFormat::BigEndian))

      buffer = Bytes.new(frame.size - 8)
      io.read_fully(buffer)
      error_message = String.new(buffer)

      close(notify: false)
      Log.trace { "  code=#{error_code.to_s}" }

      unless error_code == Error::Code::NO_ERROR
        raise ClientError.new(error_code, last_stream_id, error_message)
      end
    end

    private def read_window_update_frame(frame)
      stream = frame.stream

      raise Error.frame_size_error unless frame.size == WINDOW_UPDATE_FRAME_SIZE
      buf = io.read_bytes(UInt32, IO::ByteFormat::BigEndian)
      # reserved = buf.bit(31)
      window_size_increment = (buf & 0x7fffffff_u32).to_i32
      raise Error.protocol_error unless MINIMUM_WINDOW_SIZE <= window_size_increment <= MAXIMUM_WINDOW_SIZE

      Log.trace { "  WINDOW_SIZE_INCREMENT=#{window_size_increment}" }

      return if stream.state.closed?

      if stream.id == 0
        increment_outbound_window_size(window_size_increment)
      else
        stream.increment_outbound_window_size(window_size_increment)
      end
    end

    private def read_unsupported_frame(frame)
      frame.payload = Bytes.new(frame.size)
      io.read(frame.payload)
    end

    # Sends a frame to the connected peer.
    #
    # One may also send an Array(Frame) for the case when some frames must be
    # sliced (in order to respect max frame size) but must be sent as a single
    # block (multiplexing would cause a protocol error).
    #
    # So far this only applies to HEADERS (and PUSH_PROMISE) and CONTINUATION
    # frames, otherwise HPACK compression synchronisation could end up corrupted
    # if another HEADERS frame for another stream was sent in between.
    def send(frame : Frame | Array(Frame)) : Nil
      @mutex.to_reference.synchronize do
        case frame
        in Frame
          write(frame)
        in Array(Frame)
          frame.each { |f| write(f, flush: false) }
          io.flush
        end
      end
    end

    # Immediately writes local settings to the connection.
    #
    # This is UNSAFE and MUST only be called for sending the initial SETTINGS
    # frame. Sending changes to `#local_settings` once the connection
    # established MUST use `#send_settings` instead!
    def write_settings : Nil
      write Frame.new(HTTP2::Frame::Type::SETTINGS, streams.find(0), payload: local_settings.to_payload)
    end

    # Sends a SETTINGS frame for the current `#local_settings` values.
    def send_settings : Nil
      @mutex.to_reference.synchronize { write_settings }
    end

    private def write(frame : Frame, flush = true)
      size = frame.payload?.try(&.size.to_u32) || 0_u32
      stream = frame.stream

      Log.trace { "send #{frame.debug(color: :light_magenta)}" }
      stream.sending(frame) unless frame.type == Frame::Type::PUSH_PROMISE

      io.write_bytes((size << 8) | frame.type.to_u8, IO::ByteFormat::BigEndian)
      io.write_byte(frame.flags.to_u8)
      io.write_bytes(stream.id.to_u32, IO::ByteFormat::BigEndian)

      if (payload = frame.payload?) && (payload.size > 0)
        io.write(payload)
      end

      if flush
        io.flush
      end
    end

    # Keeps the inbound window size (when receiving DATA frames). If the
    # available size shrinks below half the initial window size, then we send a
    # WINDOW_UPDATE frame to increment it by the initial window size * the
    # number of active streams, respecting `MAXIMUM_WINDOW_SIZE`.
    private def consume_inbound_window_size(size)
      @inbound_window_size -= size
      initial_window_size = local_settings.initial_window_size

      # if @inbound_window_size <= 0
      if @inbound_window_size < (initial_window_size // 2)
        increment = Math.min(initial_window_size * streams.active_count(@type.peer), MAXIMUM_WINDOW_SIZE)
        @inbound_window_size += increment
        streams.find(0).send_window_update_frame(increment)
      end
    end

    protected def outbound_window_size
      @outbound_window_size.get(:relaxed)
    end

    # Tries to consume *size* bytes from the connection outbound window size,
    # but may return a lower value, or even 0.
    protected def consume_outbound_window_size(size)
      window_size = outbound_window_size

      while true
        return 0 if window_size == 0

        available = Math.min(size, window_size)

        window_size, success = @outbound_window_size.compare_and_set(window_size, window_size - available, :relaxed, :relaxed)
        return available if success
      end
    end

    # Increments the connection outbound window size.
    private def increment_outbound_window_size(increment) : Nil
      if outbound_window_size.to_i64 + increment > MAXIMUM_WINDOW_SIZE
        raise Error.flow_control_error
      end
      @outbound_window_size.add(increment, :relaxed)
      streams.each(&.resume_senders)
    end

    # Terminates the HTTP/2 connection.
    #
    # This will send a GOAWAY frame if *notify* is true, reporting an
    # `Error::Code` optional message if present to report an error, or
    # `Error::Code::NO_ERROR` to terminate the connection cleanly.
    #
    # NOTE: doesn't close the IO, only the HTTP/2 connection.
    def close(error : Error? = nil, notify : Bool = true)
      return if closed?

      @mutex.to_reference.synchronize do
        unless closed?
          @closed = true

          unless io.closed? || !notify
            if error
              message, code = error.message || "", error.code
            else
              message, code = "", Error::Code::NO_ERROR
            end

            payload = IO::Memory.new(8 + message.bytesize)
            payload.write_bytes(streams.last_stream_id.to_u32, IO::ByteFormat::BigEndian)
            payload.write_bytes(code.to_u32, IO::ByteFormat::BigEndian)
            payload << message

            write Frame.new(Frame::Type::GOAWAY, streams.find(0), payload: payload.to_slice)
          end
        end
      end
    rescue IO::Error
      # silence
    ensure
      {% unless flag?(:without_openssl) %}
        if @type.client? && (socket = @io).is_a?(OpenSSL::SSL::Socket::Client) && !socket.closed?
          # The socket can outlive this connection.
          socket.set_msg_callback(nil)
        end
      {% end %}
    end

    def closed?
      @closed
    end

    private def read_byte
      io.read_byte.not_nil!
    end

    private def read_stream_id
      buf = io.read_bytes(UInt32, IO::ByteFormat::BigEndian)
      {buf.bit(31), (buf & 0x7fffffff_u32).to_i32}
    end

    # RFC 9113, Section 9.2.3: HTTP/2 clients MUST treat a TLS post-handshake
    # CertificateRequest message as a connection error (Section 5.4.1) of type
    # PROTOCOL_ERROR.
    protected property received_tls_certificate_request : Bool = false

    private def check_tls_certificate_request!
      if @received_tls_certificate_request
        raise Error.protocol_error("TLS post-handshake CertificateRequest")
      end
    end

    private def install_tls_certificate_request_callback
      return unless @type.client? && (socket = @io).is_a?(OpenSSL::SSL::Socket::Client)

      socket.set_msg_callback(->(writing : Int32, version : Int32, type : Int32, buffer : Void*, length : LibC::SizeT, ssl : LibSSL::SSL, arg : Void*) {
        if !arg.null? && writing == 0 && type == LibSSL::SSL3_RT_HANDSHAKE && length > 0 && buffer.as(UInt8*).value == LibSSL::SSL3_MT_CERTIFICATE_REQUEST
          arg.as(HTTP2::Connection).received_tls_certificate_request = true
        end
      }, self.as(Void*))
    end
  end
end
