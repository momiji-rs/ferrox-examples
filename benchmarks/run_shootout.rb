# frozen_string_literal: true

require "json"
require "time"
require "net/http"
require "open3"
require "fileutils"
require "socket"
require "rbconfig"

ROOT_DIR = File.expand_path("..", __dir__)
APP_DIR = File.join(ROOT_DIR, "ai-sse-gateway")
SSE_BENCH = File.join(ROOT_DIR, "benchmarks", "sse_bench.rb")
OUT_JSON = ENV.fetch("OUT_JSON", File.join(ROOT_DIR, "benchmarks", "results.json"))

RUBY_BIN = RbConfig.ruby
FERROX_BIN = ENV.fetch("FERROX_BIN", File.join(Gem.bindir, "ferrox"))
PUMA_BIN = ENV.fetch("PUMA_BIN", File.join(Gem.bindir, "puma"))
OHA_BIN = ENV.fetch("OHA_BIN", "oha")

def free_port
  srv = TCPServer.new("127.0.0.1", 0)
  port = srv.addr[1]
  srv.close
  port
end

def descendants_of(root_pid)
  children = Hash.new { |h, k| h[k] = [] }
  Dir.glob("/proc/[0-9]*/stat").each do |stat_path|
    raw = File.read(stat_path)
    rparen = raw.rindex(")")
    next unless rparen

    pid = File.basename(File.dirname(stat_path)).to_i
    fields = raw[(rparen + 2)..].split
    ppid = fields[1].to_i
    children[ppid] << pid
  rescue StandardError
    next
  end

  tree = []
  queue = [root_pid]
  until queue.empty?
    pid = queue.shift
    tree << pid
    queue.concat(children[pid])
  end
  tree.uniq
end

def measure_pss_mb(root_pid)
  pids = if File.directory?("/proc/#{root_pid}")
    descendants_of(root_pid)
  else
    [root_pid]
  end

  total_kb = 0.0
  pids.each do |pid|
    rollup = "/proc/#{pid}/smaps_rollup"
    if File.readable?(rollup)
      content = File.read(rollup)
      if (m = content.match(/^Pss:\s+(\d+)\s+kB/))
        total_kb += m[1].to_f
        next
      end
    end
    status = "/proc/#{pid}/status"
    if File.readable?(status)
      content = File.read(status)
      if (m = content.match(/^VmRSS:\s+(\d+)\s+kB/))
        total_kb += m[1].to_f
      end
    end
  rescue StandardError
    next
  end
  (total_kb / 1024.0).round(2)
end

def wait_for_health(port, use_tls: false, timeout: 20.0)
  t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  deadline = t0 + timeout
  uri = URI("#{use_tls ? "https" : "http"}://127.0.0.1:#{port}/health")
  loop do
    begin
      http = Net::HTTP.new(uri.host, uri.port)
      http.open_timeout = 1
      http.read_timeout = 1
      if use_tls
        require "openssl"
        http.use_ssl = true
        http.verify_mode = OpenSSL::SSL::VERIFY_NONE
      end
      res = http.get(uri.request_uri)
      if res.code == "200"
        return ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000.0).round(2)
      end
    rescue StandardError
      nil
    end
    raise "Timed out waiting for #{uri}" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

    sleep 0.005
  end
end

def stop_process(pid)
  return unless pid

  Process.kill("TERM", pid)
  100.times do
    return if Process.waitpid(pid, Process::WNOHANG)
    sleep 0.05
  end
  Process.kill("KILL", pid)
  Process.waitpid(pid)
rescue Errno::ESRCH, Errno::ECHILD
  nil
end

def spawn_server(spec, port, tls_cert: nil, tls_key: nil)
  env = {
    "RUBYOPT" => "--yjit",
    "HOST" => "127.0.0.1",
    "PORT" => port.to_s,
    "SERVER_NAME" => spec[:label],
    "SERVER_MODE" => spec[:mode].to_s
  }

  cmd = case spec[:kind]
  when :ferrox
    env["CACHE_BACKEND"] = "ferrox"
    env["WORKERS"] = spec[:workers].to_s
    env["MODE"] = spec[:mode].to_s
    env["FIBER_SCHEDULER"] = "true"
    if tls_cert && tls_key
      env["TLS_CERT"] = tls_cert
      env["TLS_KEY"] = tls_key
    end
    [FERROX_BIN, "-C", File.join(APP_DIR, "ferrox.rb"), File.join(APP_DIR, "config.ru")]
  when :puma
    env["USE_RACK_CORS"] = "1"
    env["CACHE_BACKEND"] = "local"
    env["WORKERS"] = spec[:workers].to_s
    env["MIN_THREADS"] = spec[:min_threads].to_s
    env["MAX_THREADS"] = spec[:max_threads].to_s
    [PUMA_BIN, "-C", File.join(APP_DIR, "puma.rb"), File.join(APP_DIR, "config.ru")]
  else
    raise "Unknown server kind: #{spec[:kind]}"
  end

  pid = Process.spawn(env, *cmd, chdir: ROOT_DIR, out: File::NULL, err: "/tmp/shootout_#{spec[:id]}.log")
  ready_ms = wait_for_health(port, use_tls: !tls_cert.nil?)
  [pid, ready_ms]
end

def run_oha(args, expected_statuses: %w[200 204])
  cmd = [OHA_BIN, "--no-tui", "--output-format", "json", *args]
  out, err, status = Open3.capture3(*cmd)
  raise "oha failed (#{cmd.join(" ")}): #{err}\n#{out}" unless status.success?

  data = JSON.parse(out)
  summary = data.fetch("summary", {})
  pcts = data.fetch("latencyPercentiles", {})
  status_dist = data.fetch("statusCodeDistribution", {})
  error_dist = data.fetch("errorDistribution", {})
  real_errors = error_dist.reject { |k, _| k.to_s.include?("aborted due to deadline") }
  if status_dist.empty? || !real_errors.empty? || status_dist.keys.any? { |k| !expected_statuses.include?(k.to_s) }
    raise "oha returned unexpected statuses/errors (#{cmd.join(" ")}): statuses=#{status_dist.inspect}, errors=#{error_dist.inspect}"
  end
  {
    req_per_sec: summary.fetch("requestsPerSec", 0.0).to_f.round(1),
    p50_ms: (pcts.fetch("p50", 0.0).to_f * 1000.0).round(2),
    p99_ms: (pcts.fetch("p99", 0.0).to_f * 1000.0).round(2),
    statuses: status_dist
  }
end

def run_sse_bench(port, concurrency: 300)
  out, err, status = Open3.capture3(
    RUBY_BIN, SSE_BENCH,
    "--host", "127.0.0.1",
    "--port", port.to_s,
    "--concurrency", concurrency.to_s,
    "--path", "/v1/chat/stream?tokens=20&delay_ms=25"
  )
  raise "sse_bench failed: #{err}\n#{out}" unless status.success?

  JSON.parse(out)
end

def generate_self_signed_cert(dir)
  FileUtils.mkdir_p(dir)
  cert = File.join(dir, "cert.pem")
  key = File.join(dir, "key.pem")
  return [cert, key] if File.exist?(cert) && File.exist?(key)

  ok = system(
    "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
    "-keyout", key, "-out", cert, "-days", "7",
    "-subj", "/CN=127.0.0.1",
    "-addext", "subjectAltName=IP:127.0.0.1,DNS:localhost",
    out: File::NULL, err: File::NULL
  )
  raise "openssl cert generation failed" unless ok

  [cert, key]
end

SERVERS = [
  { id: "ferrox_ractor_8w", label: "Ferrox :ractor (8w)", kind: :ferrox, workers: 8, mode: :ractor },
  { id: "puma_single_16t", label: "Puma single (1w x 16t)", kind: :puma, workers: 0, min_threads: 4, max_threads: 16, mode: :single },
  { id: "puma_cluster_8w", label: "Puma cluster (8w x 16t)", kind: :puma, workers: 8, min_threads: 4, max_threads: 16, mode: :cluster }
].freeze

results = {
  meta: {
    ruby_version: RUBY_VERSION,
    yjit: !!(defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled?),
    cpu_cores: `nproc 2>/dev/null`.strip.to_i,
    timestamp: Time.now.utc.iso8601
  },
  cold_start_ms: {},
  workloads: {}
}

$stdout.sync = true
puts "=== Ferrox Shootout Starting (CPU cores: #{results[:meta][:cpu_cores]}, Ruby #{RUBY_VERSION}) ==="

# F. Cold startup benchmark (5 runs each for Ferrox 8w vs Puma cluster 8w)
[SERVERS[0], SERVERS[2]].each do |spec|
  samples = 5.times.map do
    port = free_port
    pid, ready_ms = spawn_server(spec, port)
    stop_process(pid)
    ready_ms
  end.sort
  median = samples[samples.length / 2]
  results[:cold_start_ms][spec[:id]] = { label: spec[:label], samples_ms: samples, median_ms: median }
  puts "[Cold Start] #{spec[:label]}: median=#{median} ms (samples=#{samples.inspect})"
end

# Run A..D for each server
SERVERS.each do |spec|
  port = free_port
  pid, _ = spawn_server(spec, port)
  base_url = "http://127.0.0.1:#{port}"
  pss_boot = measure_pss_mb(pid)

  puts "\n--- Benchmarking #{spec[:label]} (port=#{port}, boot PSS=#{pss_boot} MB) ---"

  # Warmup
  run_oha(["-z", "2s", "-c", "16", "#{base_url}/v1/cache/hot"])

  compute = run_oha(["-z", "10s", "-c", "64", "#{base_url}/v1/compute?work=150"])
  puts "  [A] Parallel CPU (/v1/compute): #{compute[:req_per_sec]} req/s | p50=#{compute[:p50_ms]}ms p99=#{compute[:p99_ms]}ms | statuses=#{compute[:statuses]}"

  cache = run_oha(["-z", "10s", "-c", "64", "#{base_url}/v1/cache/hot"])
  puts "  [B] Shared Cache (/v1/cache/hot): #{cache[:req_per_sec]} req/s | p50=#{cache[:p50_ms]}ms p99=#{cache[:p99_ms]}ms | statuses=#{cache[:statuses]}"

  cors = run_oha([
    "-z", "10s", "-c", "64", "-m", "OPTIONS",
    "-H", "Origin: https://tenant-499.example.com",
    "-H", "Access-Control-Request-Method: POST",
    "#{base_url}/v1/chat/stream"
  ])
  puts "  [C] 500-Origin CORS Preflight: #{cors[:req_per_sec]} req/s | p50=#{cors[:p50_ms]}ms p99=#{cors[:p99_ms]}ms | statuses=#{cors[:statuses]}"

  sse = run_sse_bench(port, concurrency: 300)
  puts "  [D] 300 Concurrent SSE Streams: #{sse["succeeded"]}/#{sse["concurrency"]} ok | wall=#{sse["wall_ms"]}ms | total_p50=#{sse["total_p50_ms"]}ms total_p99=#{sse["total_p99_ms"]}ms"

  pss_loaded = measure_pss_mb(pid)
  puts "  [RAM] Steady Loaded PSS: #{pss_loaded} MB"

  results[:workloads][spec[:id]] = {
    label: spec[:label],
    boot_pss_mb: pss_boot,
    loaded_pss_mb: pss_loaded,
    compute: compute,
    cache: cache,
    cors_preflight: cors,
    sse_300: sse
  }
ensure
  stop_process(pid)
end

# E. Native rustls TLS HTTP/2 (h2) on Ferrox :ractor (8w)
tls_cert, tls_key = generate_self_signed_cert("/tmp/ferrox_bench_tls")
h2_port = free_port
h2_pid, _ = spawn_server(SERVERS[0], h2_port, tls_cert: tls_cert, tls_key: tls_key)
begin
  puts "\n--- Benchmarking Ferrox Native rustls HTTPS + HTTP/2 (h2) ---"
  run_oha(["--http2", "--insecure", "-z", "2s", "-c", "16", "https://127.0.0.1:#{h2_port}/v1/cache/hot"])
  h2_res = run_oha(["--http2", "--insecure", "-z", "10s", "-c", "64", "https://127.0.0.1:#{h2_port}/v1/cache/hot"])
  h2_pss = measure_pss_mb(h2_pid)
  puts "  [E] Native TLS h2 (/v1/cache/hot): #{h2_res[:req_per_sec]} req/s | p50=#{h2_res[:p50_ms]}ms p99=#{h2_res[:p99_ms]}ms | PSS=#{h2_pss} MB"
  results[:http2_tls] = h2_res.merge(loaded_pss_mb: h2_pss)
ensure
  stop_process(h2_pid)
end

FileUtils.mkdir_p(File.dirname(OUT_JSON))
File.write(OUT_JSON, JSON.pretty_generate(results))
puts "\nSaved raw results to #{OUT_JSON}"
