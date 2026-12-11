# frozen_string_literal: true

require_relative "app"
require "kino"

variant = ARGV[0] || "ractor"
port = Integer(ARGV[1] || "9292")
workers = Integer(ARGV[2] || "8")

case variant
when "ractor"
  CatalogApp.ractorize!
  require "i18n/ractorize"
  mode = :ractor
  threads = 1
when "threaded"
  mode = :threaded
  threads = 5
else
  abort("Unknown variant: #{variant}")
end

server = Kino::Server.new(
  CatalogApp.instance,
  bind: "127.0.0.1",
  port: port,
  workers: workers,
  threads: threads,
  mode: mode,
  log_requests: false
)
server.run
