# frozen_string_literal: true

require_relative "app"
require "kino"

mode = (ARGV[0] || "ractor").to_sym
port = Integer(ARGV[1] || "9292")
workers = Integer(ARGV[2] || "8")
threads = Integer(ARGV[3] || "8")

server = Kino::Server.new(
  RealtimeHub::App.new(asset_path: RealtimeHub.ensure_asset!, server_label: "kino-#{mode}-#{workers}x#{threads}"),
  bind: "127.0.0.1",
  port: port,
  workers: workers,
  threads: threads,
  mode: mode,
  log_requests: false
)
server.run
