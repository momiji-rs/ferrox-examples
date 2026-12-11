# frozen_string_literal: true

$LOAD_PATH.unshift(ENV["FERROX_LIB"]) if ENV["FERROX_LIB"] && !ENV["FERROX_LIB"].empty?
require_relative "app"
require "ferrox"

mode = (ARGV[0] || "ractor").to_sym
port = Integer(ARGV[1] || "9292")
workers = Integer(ARGV[2] || "8")
sched_arg = ARGV[3] || "direct"
processes = Integer(ARGV[4] || "1")
tls_cert = ARGV[5]
tls_key = ARGV[6]

opts = {
  host: "127.0.0.1",
  port: port,
  processes: processes,
  workers: workers,
  mode: mode,
  fiber_scheduler: sched_arg != "direct"
}
if tls_cert && !tls_cert.empty? && tls_key && !tls_key.empty?
  opts[:tls_cert] = tls_cert
  opts[:tls_key] = tls_key
end

server = Ferrox::Server.new(
  RealtimeHub::App.new(asset_path: RealtimeHub.ensure_asset!, server_label: "ferrox-#{processes}p-#{workers}w-#{mode}"),
  **opts
)
server.run
