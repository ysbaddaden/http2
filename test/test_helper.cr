require "minitest/autorun"
require "../src/client"
require "../src/server"

class HTTP::Server
  def public_handle_client(io)
    handle_client(io)
  end
end

module AsyncTest
  @exception : Exception?

  def before_setup
    super
    @done = @exception = nil
  end

  def after_teardown
    @done = @exception = nil
    super
  end

  def wait
    loop do
      Fiber.yield
      break if @done
    end

    if exception = @exception
      raise exception
    end
  end

  def async(&block)
    @done = false

    spawn do
      begin
        block.call
      rescue ex
        @exception = ex
      ensure
        @done = true
      end
    end
  end
end

module HTTP2
  module TestHelpers
    def new_connection(type : Connection::Type, *frames)
      io = IO::Memory.new
      frames.each { |frame| write_frame(io, *frame) }
      io.rewind
      Connection.new(io, type)
    end

    def write_frame(io : IO, type : Frame::Type, flags : Frame::Flags, stream_id : Int, payload : Bytes? = nil)
      size = payload.try(&.size.to_u32) || 0_u32
      io.write_bytes((size << 8) | type.to_u8, IO::ByteFormat::BigEndian)
      io.write_byte(flags.to_u8)
      io.write_bytes(stream_id.to_u32, IO::ByteFormat::BigEndian)
      io.write(payload) if payload
    end
  end
end

class Minitest::Test
  include AsyncTest
  include HTTP2::TestHelpers

  def tls_server_context(alpn : String? = "h2", tls13 = false)
    context = OpenSSL::SSL::Context::Server.new
    context.certificate_chain = "ssl/server.crt"
    context.private_key = "ssl/server.key"
    context.alpn_protocol = alpn if alpn
    context.add_options(OpenSSL::SSL::Options::NO_TLS_V1 | OpenSSL::SSL::Options::NO_TLS_V1_1 | OpenSSL::SSL::Options::NO_TLS_V1_2) if tls13
    context
  end

  def tls_client_context(alpn : String? = "h2", tls13 = false)
    context = OpenSSL::SSL::Context::Client.new
    context.verify_mode = OpenSSL::SSL::VerifyMode::NONE
    context.alpn_protocol = alpn if alpn
    context.add_options(OpenSSL::SSL::Options::NO_TLS_V1 | OpenSSL::SSL::Options::NO_TLS_V1_1 | OpenSSL::SSL::Options::NO_TLS_V1_2) if tls13
    context
  end

  def new_client(address, tls = OpenSSL::SSL::Context::Client.insecure, protocol : HTTP::Client::Protocol = :h2c)
    client = HTTP::Client.new(address.address, address.port, tls: tls, protocol: protocol)
    client.read_timeout = 2.seconds
    client.write_timeout = 2.seconds
    client
  end
end
