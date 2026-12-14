require "./test_helper"
require "../src/server"

class HTTP2ResponseCleanupTest < Minitest::Test
  private class Server < HTTP::Server
    def handle_request(context)
      super(context)
    end
  end

  private class FailingResponse < HTTP::Server::Response
    getter attempts = 0

    def close : Nil
      @attempts += 1
      raise IO::Error.new("Disconnected")
    end
  end

  def test_finalization_failure_does_not_escape_request_boundary
    connection = new_connection(:server)
    stream = connection.streams.create(state: HTTP2::Stream::State::OPEN)
    response = FailingResponse.new(stream)
    context = HTTP::Server::Context.new(HTTP::Request.new("GET", "/"), response)
    called = false
    server = Server.new { |_context| called = true }

    server.handle_request(context)

    assert called
    assert_equal 1, response.attempts
  end

  def test_request_io_failure_still_finalizes_response
    connection = new_connection(:server)
    stream = connection.streams.create(state: HTTP2::Stream::State::OPEN)
    response = FailingResponse.new(stream)
    context = HTTP::Server::Context.new(HTTP::Request.new("GET", "/"), response)
    server = Server.new { |_context| raise IO::Error.new("Disconnected") }

    server.handle_request(context)

    assert_equal 1, response.attempts
  end

  def test_closed_stream_cleanup_does_not_write
    io = IO::Memory.new
    connection = HTTP2::Connection.new(io, :server)
    stream = connection.streams.create(state: HTTP2::Stream::State::CLOSED)
    response = HTTP::Server::Response.new(stream)

    response.close
    response.close

    assert_equal 0, io.size
  end

  def test_closed_connection_cleanup_does_not_write
    io = IO::Memory.new
    connection = HTTP2::Connection.new(io, :server)
    stream = connection.streams.create(state: HTTP2::Stream::State::OPEN)
    connection.close(notify: false)
    response = HTTP::Server::Response.new(stream)

    response.close

    assert_equal 0, io.size
  end
end
