# frozen_string_literal: true

require "json"
require "net/http"
require "rbconfig"
require "socket"
require "timeout"

RUBY_BIN = ENV.fetch("RUBY_BIN", RbConfig.ruby)
PUMA_BIN = ENV.fetch("PUMA_BIN", File.join(Gem.bindir, "puma"))
DIR = __dir__

def free_port
  s = TCPServer.new("127.0.0.1", 0)
  p = s.addr[1]
  s.close
  p
end

PORT = free_port
WORKERS = Integer(ENV.fetch("WORKERS", "8"))

SERVERS = [
  {
    id: "ferrox_fiber",
    name: "Ferrox :ractor (8w, fiber)",
    env: {},
    cmd: [RUBY_BIN, "--yjit", File.join(DIR, "run_ferrox.rb"), "ractor", PORT.to_s, WORKERS.to_s, "fiber", "1"]
  },
  {
    id: "ferrox_hybrid",
    name: "Ferrox hybrid (8p x 1w, fiber)",
    env: {},
    cmd: [RUBY_BIN, "--yjit", File.join(DIR, "run_ferrox.rb"), "threaded", PORT.to_s, "1", "fiber", WORKERS.to_s]
  },
  {
    id: "kino_8x1",
    name: "Kino 0.8 :ractor (8x1)",
    env: {},
    cmd: [RUBY_BIN, "--yjit", File.join(DIR, "run_kino.rb"), "ractor", PORT.to_s, WORKERS.to_s, "1"]
  },
  {
    id: "kino_8x8",
    name: "Kino 0.8 :ractor (8x8)",
    env: {},
    cmd: [RUBY_BIN, "--yjit", File.join(DIR, "run_kino.rb"), "ractor", PORT.to_s, WORKERS.to_s, "8"]
  },
  {
    id: "puma_single",
    name: "Puma 8.2 single (1w x 16t)",
    env: { "HOST" => "127.0.0.1", "PORT" => PORT.to_s, "WORKERS" => "0", "THREADS" => "16", "RUBYOPT" => "--yjit" },
    cmd: [PUMA_BIN, "-C", File.join(DIR, "puma.rb"), File.join(DIR, "config.ru")]
  },
  {
    id: "puma_cluster",
    name: "Puma 8.2 cluster (8w x 8t)",
    env: { "HOST" => "127.0.0.1", "PORT" => PORT.to_s, "WORKERS" => WORKERS.to_s, "THREADS" => "8", "RUBYOPT" => "--yjit" },
    cmd: [PUMA_BIN, "-C", File.join(DIR, "puma.rb"), File.join(DIR, "config.ru")]
  }
].freeze

ENDPOINTS = [
  { key: :fast, label: "GET /api/fast (JSON)", url: "http://127.0.0.1:#{PORT}/api/fast" },
  { key: :ssr, label: "GET /ssr/article (SSR CPU)", url: "http://127.0.0.1:#{PORT}/ssr/article" },
  { key: :bff, label: "GET /bff/dashboard?io_ms=20", url: "http://127.0.0.1:#{PORT}/bff/dashboard?io_ms=20" }
].freeze

def port_open?
  TCPSocket.new("127.0.0.1", PORT).close
  true
rescue Errno::ECONNREFUSED, Errno::EHOSTUNREACH
  false
end

def wait_for_port_free(timeout: 10)
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
  while port_open?
    raise "Port #{PORT} still bound!" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

    sleep 0.05
  end
end

def wait_for_ready
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 20
  loop do
    begin
      r1 = Net::HTTP.get_response(URI("http://127.0.0.1:#{PORT}/health"))
      r2 = Net::HTTP.get_response(URI("http://127.0.0.1:#{PORT}/ssr/article"))
      return if r1.code == "200" && r1.body.include?("\"ok\"") &&
                r2.code == "200" && r2.body.include?("Production Architecture Report")
    rescue Errno::ECONNREFUSED, Errno::ECONNRESET, EOFError, Net::ReadTimeout
      nil
    end
    raise "Server failed to become ready within 20s" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

    sleep 0.05
  end
end

def measure_tree_rss_mb(root_pid)
  lines = `ps -eo pid=,ppid=,rss=`.lines
  children = Hash.new { |h, k| h[k] = [] }
  rss_map = {}
  lines.each do |l|
    pid, ppid, rss = l.strip.split(/\s+/).map(&:to_i)
    next unless pid && pid.positive?

    children[ppid] << pid
    rss_map[pid] = rss
  end

  total_kb = 0
  queue = [root_pid]
  seen = {}
  until queue.empty?
    p = queue.shift
    next if seen[p]

    seen[p] = true
    total_kb += (rss_map[p] || 0)
    queue.concat(children[p])
  end
  (total_kb / 1024.0).round(1)
end

def run_wrk(url)
  IO.popen(["wrk", "-t", "8", "-c", "64", "-d", "1s", "--timeout", "10s", url], &:read)
  out = IO.popen(["wrk", "-t", "8", "-c", "64", "-d", "5s", "--timeout", "10s", "--latency", url], &:read)
  req_sec = out[/Requests\/sec:\s+([\d.]+)/, 1]&.to_f || 0.0
  p50 = out[/50%\s+([\d.]+\w+)/, 1] || "-"
  p99 = out[/99%\s+([\d.]+\w+)/, 1] || "-"
  non_2xx = out[/Non-2xx or 3xx responses:\s+(\d+)/, 1].to_i
  sock_errs = out[/Socket errors:\s+(.+)/, 1]
  if non_2xx.positive? || sock_errs
    raise "wrk errors on #{url}: non_2xx=#{non_2xx} sock_errs=#{sock_errs.inspect}\n#{out}"
  end
  { rps: req_sec.round(1), p50: p50, p99: p99 }
end

$stdout.sync = true
results = {}

SERVERS.each do |srv|
  wait_for_port_free
  puts ">>> Starting #{srv[:name]} (port #{PORT}) ..."
  log_path = "/tmp/mixed_ssr_#{srv[:id]}.log"
  pid = Process.spawn(srv[:env], *srv[:cmd], chdir: DIR, out: log_path, err: log_path)

  begin
    wait_for_ready
    srv_res = {}
    ENDPOINTS.each do |ep|
      r = run_wrk(ep[:url])
      srv_res[ep[:key]] = r
      puts format("  %-30s %10.1f req/s  (p50: %s | p99: %s)", ep[:label], r[:rps], r[:p50], r[:p99])
    end
    rss_mb = measure_tree_rss_mb(pid)
    srv_res[:rss_mb] = rss_mb
    puts format("  %-30s %10.1f MB", "Process tree RSS", rss_mb)
    results[srv[:name]] = srv_res
  ensure
    begin
      Process.kill("TERM", pid)
      Timeout.timeout(5) { Process.wait(pid) }
    rescue StandardError
      Process.kill("KILL", pid) rescue nil
      Process.wait(pid) rescue nil
    end
  end
end

if ENV["OUT_JSON"]
  File.write(ENV["OUT_JSON"], JSON.pretty_generate(results))
end

puts "\n=== mixed-ssr-bff Summary ==="
puts format("%-30s | %-18s | %-18s | %-18s | %s", "Server", "/api/fast", "/ssr/article", "/bff/dashboard", "RSS")
puts "-" * 106
results.each do |name, data|
  puts format(
    "%-30s | %9.1f (%-6s) | %9.1f (%-6s) | %9.1f (%-6s) | %.1f MB",
    name,
    data[:fast][:rps], data[:fast][:p99],
    data[:ssr][:rps], data[:ssr][:p99],
    data[:bff][:rps], data[:bff][:p99],
    data[:rss_mb]
  )
end
