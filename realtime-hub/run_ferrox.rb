# frozen_string_literal: true

require_relative "app"
require "ferrox"

mode = (ARGV[0] || "ractor").to_sym
port = Integer(ARGV[1] || "9292")
workers = Integer(ARGV[2] || "8")
sched_arg = ARGV[3] || "direct"
tls_cert = ARGV[4]
tls_key = ARGV[5]

opts = {
  host: "127.0.0.1",
  port: port,
  workers: workers,
  mode: mode,
  fiber_scheduler: sched_arg != "direct"
}
if tls_cert && !tls_cert.empty? && tls_key && !tls_key.empty?
  opts[:tls_cert] = tls_cert
  opts[:tls_key] = tls_key
end

server = Ferrox::Server.new(
  RealtimeHub::App.new(asset_path: RealtimeHub.ensure_asset!, server_label: "ferrox-#{mode}"),
  **opts
)
server.run
