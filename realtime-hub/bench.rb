# frozen_string_literal: true

require "fileutils"
require "json"
require "net/http"
require "open3"
require "rbconfig"
require "socket"
require "timeout"
require_relative "app"

RUBY_BIN = ENV.fetch("RUBY_BIN", RbConfig.ruby)
PUMA_BIN = ENV.fetch("PUMA_BIN", File.join(Gem.bindir, "puma"))
DIR = __dir__
WS_BENCH = File.join(DIR, "ws_bench.rb")

RealtimeHub.ensure_asset!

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
    id: "ferrox",
    name: "Ferrox :ractor (8w)",
    env: {},
    cmd: [RUBY_BIN, "--yjit", File.join(DIR, "run_ferrox.rb"), "ractor", PORT.to_s, WORKERS.to_s, "direct", "1"]
  },
  {
    id: "ferrox_hybrid",
    name: "Ferrox hybrid (8p x 1w)",
    env: {},
    cmd: [RUBY_BIN, "--yjit", File.join(DIR, "run_ferrox.rb"), "threaded", PORT.to_s, "1", "direct", WORKERS.to_s]
  },
  {
    id: "kino",
    name: "Kino 0.8 :ractor (8x8)",
    env: {},
    cmd: [RUBY_BIN, "--yjit", File.join(DIR, "run_kino.rb"), "ractor", PORT.to_s, WORKERS.to_s, "8"]
  },
  {
    id: "puma",
    name: "Puma 8.2 cluster (8w x 8t)",
    env: { "HOST" => "127.0.0.1", "PORT" => PORT.to_s, "WORKERS" => WORKERS.to_s, "THREADS" => "8", "RUBYOPT" => "--yjit" },
    cmd: [PUMA_BIN, "-C", File.join(DIR, "puma.rb"), File.join(DIR, "config.ru")]
  }
].freeze

def port_open?(port = PORT)
  TCPSocket.new("127.0.0.1", port).close
  true
rescue Errno::ECONNREFUSED, Errno::EHOSTUNREACH
  false
end

def wait_for_port_free(port = PORT, timeout: 10)
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
  while port_open?(port)
    raise "Port #{port} still bound!" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

    sleep 0.05
  end
end

def wait_for_ready(port = PORT, use_tls: false)
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 20
  loop do
    begin
      http = Net::HTTP.new("127.0.0.1", port)
      http.open_timeout = 1
      http.read_timeout = 1
      if use_tls
        require "openssl"
        http.use_ssl = true
        http.verify_mode = OpenSSL::SSL::VERIFY_NONE
      end
      res = http.get("/health")
      return if res.code == "200" && res.body.include?("\"ok\"")
    rescue StandardError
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
  mb_sec = out[/Transfer\/sec:\s+([\d.]+\w+)/, 1] || "-"
  p99 = out[/99%\s+([\d.]+\w+)/, 1] || "-"
  non_2xx = out[/Non-2xx or 3xx responses:\s+(\d+)/, 1].to_i
  sock_errs = out[/Socket errors:\s+(.+)/, 1]
  if non_2xx.positive? || sock_errs
    raise "wrk errors on #{url}: non_2xx=#{non_2xx} sock_errs=#{sock_errs.inspect}\n#{out}"
  end
  { rps: req_sec.round(1), transfer: mb_sec, p99: p99 }
end

def run_ws_bench(port)
  out, err, status = Open3.capture3(
    RUBY_BIN, WS_BENCH,
    "--host", "127.0.0.1",
    "--port", port.to_s,
    "--concurrency", "32",
    "--messages", "20"
  )
  raise "ws_bench failed: #{err}\n#{out}" unless status.success?

  JSON.parse(out)
end

def stop_pid(pid)
  Process.kill("TERM", pid)
  Timeout.timeout(5) { Process.wait(pid) }
rescue StandardError
  Process.kill("KILL", pid) rescue nil
  Process.wait(pid) rescue nil
end

$stdout.sync = true
results = {}

SERVERS.each do |srv|
  wait_for_port_free
  puts ">>> Starting #{srv[:name]} (port #{PORT}) ..."
  log_path = "/tmp/realtime_hub_#{srv[:id]}.log"
  pid = Process.spawn(srv[:env], *srv[:cmd], chdir: DIR, out: log_path, err: log_path)

  begin
    wait_for_ready
    asset = run_wrk("http://127.0.0.1:#{PORT}/assets/bundle.bin")
    puts format("  %-32s %8.1f req/s | %s (p99: %s)", "GET /assets/bundle.bin (256 KB)", asset[:rps], asset[:transfer], asset[:p99])

    ws = run_ws_bench(PORT)
    puts format("  %-32s %d/%d ok | %8.1f msg/s | rtt p50=%.3fms p99=%.3fms",
                "WS /ws (32x20 echo)", ws["total_round_trips"], ws["expected_round_trips"],
                ws["msgs_per_sec"], ws["rtt_p50_ms"], ws["rtt_p99_ms"])

    rss_mb = measure_tree_rss_mb(pid)
    puts format("  %-32s %8.1f MB", "Process tree RSS", rss_mb)

    results[srv[:name]] = { asset: asset, ws: ws, rss_mb: rss_mb }
  ensure
    stop_pid(pid)
  end
end

# Verify Ferrox Native rustls HTTPS + HTTP/2 (h2)
tls_dir = "/tmp/ferrox_rt_tls"
FileUtils.mkdir_p(tls_dir)
cert = File.join(tls_dir, "cert.pem")
key = File.join(tls_dir, "key.pem")
unless File.exist?(cert) && File.exist?(key)
  ok = system(
    "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
    "-keyout", key, "-out", cert, "-days", "7",
    "-subj", "/CN=127.0.0.1",
    "-addext", "subjectAltName=IP:127.0.0.1,DNS:localhost",
    out: File::NULL, err: File::NULL
  )
  raise "openssl failed" unless ok
end

h2_port = free_port
wait_for_port_free(h2_port)
h2_pid = Process.spawn({}, RUBY_BIN, "--yjit", File.join(DIR, "run_ferrox.rb"), "ractor", h2_port.to_s, WORKERS.to_s, "direct", "1", cert, key, chdir: DIR, out: "/tmp/realtime_hub_h2.log", err: "/tmp/realtime_hub_h2.log")
begin
  wait_for_ready(h2_port, use_tls: true)
  hdr_out, status = Open3.capture2("curl", "-sk", "--http2", "-i", "https://127.0.0.1:#{h2_port}/health")
  raise "curl h2 /health failed" unless status.success? && hdr_out.include?("HTTP/2 200") && hdr_out.include?("\"HTTP/2\"")

  bin_out, status2 = Open3.capture2("curl", "-sk", "--http2", "-o", "/dev/null", "-w", "%{http_version}:%{http_code}:%{size_download}", "https://127.0.0.1:#{h2_port}/assets/bundle.bin")
  raise "curl h2 /assets/bundle.bin failed: #{bin_out}" unless status2.success? && bin_out == "2:200:262144"

  puts "\n>>> Ferrox Native rustls HTTP/2 (h2) verified: /health -> HTTP/2 200, /assets/bundle.bin -> #{bin_out}"
  results[:http2_tls_verified] = bin_out
ensure
  stop_pid(h2_pid)
end

if ENV["OUT_JSON"]
  File.write(ENV["OUT_JSON"], JSON.pretty_generate(results))
end
