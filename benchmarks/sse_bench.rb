# frozen_string_literal: true

require "socket"
require "json"
require "optparse"

options = {
  host: "127.0.0.1",
  port: 8080,
  path: "/v1/chat/stream?tokens=20&delay_ms=25",
  concurrency: 300,
  timeout: 30.0
}

OptionParser.new do |opts|
  opts.on("--host HOST") { |v| options[:host] = v }
  opts.on("--port PORT", Integer) { |v| options[:port] = v }
  opts.on("--path PATH") { |v| options[:path] = v }
  opts.on("-c", "--concurrency N", Integer) { |v| options[:concurrency] = v }
  opts.on("--timeout SEC", Float) { |v| options[:timeout] = v }
end.parse!

host = options[:host]
port = options[:port]
path = options[:path]
concurrency = options[:concurrency]
timeout = options[:timeout]

request_bytes = +"GET #{path} HTTP/1.1\r\nHost: #{host}:#{port}\r\nAccept: text/event-stream\r\nConnection: close\r\n\r\n"

def percentile(sorted, pct)
  return 0.0 if sorted.empty?

  idx = ((sorted.length - 1) * pct).round
  sorted[idx]
end

wall_t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
results = Array.new(concurrency)

threads = concurrency.times.map do |idx|
  Thread.new do
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    sock = nil
    ttfb_ms = nil
    done_seen = false
    events = 0
    err = nil

    begin
      sock = TCPSocket.new(host, port)
      sock.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY, 1)
      sock.write(request_bytes)

      # Read status line + headers
      status_line = sock.gets("\n")
      unless status_line&.include?("200")
        raise "unexpected status: #{status_line.inspect}"
      end

      loop do
        line = sock.gets("\n")
        raise "EOF before headers end" if line.nil?
        break if line == "\r\n" || line == "\n"
      end

      # Stream lines until [DONE] or EOF
      while (line = sock.gets("\n"))
        if line.include?("data:")
          ttfb_ms ||= (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000.0
          events += 1
          if line.include?("[DONE]")
            done_seen = true
            break
          end
        end
        if (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) > timeout
          raise "stream timeout after #{timeout}s"
        end
      end
      raise "stream closed before [DONE] (events=#{events})" unless done_seen
    rescue StandardError => e
      err = "#{e.class}: #{e.message}"
    ensure
      sock&.close
    end

    total_ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000.0
    results[idx] = { ok: err.nil?, ttfb_ms: ttfb_ms, total_ms: total_ms, events: events, error: err }
  end
end

threads.each(&:join)
wall_ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - wall_t0) * 1000.0

ok_rows = results.select { |r| r[:ok] }
err_rows = results.reject { |r| r[:ok] }
ttfbs = ok_rows.map { |r| r[:ttfb_ms] }.compact.sort
totals = ok_rows.map { |r| r[:total_ms] }.sort

summary = {
  concurrency: concurrency,
  succeeded: ok_rows.size,
  failed: err_rows.size,
  wall_ms: wall_ms.round(2),
  ttfb_p50_ms: percentile(ttfbs, 0.50).round(2),
  ttfb_p99_ms: percentile(ttfbs, 0.99).round(2),
  total_p50_ms: percentile(totals, 0.50).round(2),
  total_p99_ms: percentile(totals, 0.99).round(2),
  sample_error: err_rows.first&.dig(:error)
}

puts JSON.pretty_generate(summary)
exit(err_rows.empty? ? 0 : 1)
