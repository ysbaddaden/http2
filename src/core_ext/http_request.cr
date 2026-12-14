require "http/request"

class HTTP::Request
  # :nodoc:
  #
  # Custom constructor to create Request from HTTP1::Connection and
  # HTTP2::Connection alike, avoiding to dup *headers* for example.
  def initialize(@headers : Headers, @body : IO?, @version : String)
    @method = headers[":method"]
    @resource = headers[":path"]
  end

  def scheme : String?
    @headers[":scheme"]?
  end

  def authority : String?
    @headers[":authority"]? || @headers["host"]?
  end

  def hostname : String?
    return unless authority = self.authority

    host, _, port = authority.rpartition(':')
    if host.empty?
      # no colon in authority
      host = authority
    else
      port = port.to_i?(whitespace: false)
      unless port && Socket::IPAddress.valid_port?(port)
        # what we identified as port is not valid, so use the entire authority
        host = authority
      end
    end

    URI.unwrap_ipv6(host)
  end

  def keep_alive?
    keep_alive = @version == "HTTP/1.1"
    if values = @headers.get?("connection")
      values.each do |value|
        value.split(',') do |token|
          token = token.strip
          if token.compare("close", case_insensitive: true) == 0
            return false
          elsif token.compare("keep-alive", case_insensitive: true) == 0
            keep_alive = true
          end
        end
      end
    end
    keep_alive
  end
end
