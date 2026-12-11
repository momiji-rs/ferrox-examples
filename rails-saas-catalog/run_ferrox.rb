# frozen_string_literal: true

$LOAD_PATH.unshift(ENV["FERROX_LIB"]) if ENV["FERROX_LIB"] && !ENV["FERROX_LIB"].empty?
require_relative "app"
require "ferrox"

mode = (ARGV[0] || "ractor").to_sym
port = Integer(ARGV[1] || "9292")
workers = Integer(ARGV[2] || "8")
sched_arg = ARGV[3] || "direct"
processes = Integer(ARGV[4] || "1")
fiber_scheduler = sched_arg != "direct"

if mode == :ractor
  CatalogApp.ractorize!
  require "i18n/ractorize"
end

opts = {
  host: "127.0.0.1",
  port: port,
  processes: processes,
  workers: workers,
  mode: mode,
  fiber_scheduler: fiber_scheduler
}
if processes > 1
  opts[:before_fork] = -> { ActiveRecord::Base.connection_handler.clear_all_connections!(:all) }
end

server = Ferrox::Server.new(CatalogApp.instance, **opts)
server.run
