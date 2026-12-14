require "openssl"
require "../src/client"

unless ENV["CI"]?
  HTTP2::Log.level = Log::Severity::Trace
end

protocol = ARGV[0]? || "h1"
uri = ARGV[1] || "http://localhost:9292"

response = HTTP::Client.get(uri, protocol: HTTP::Client::Protocol.parse(protocol))
pp response
