# frozen_string_literal: true

require "socket"
require "digest/sha1"
require "json"
require "optparse"
require_relative "app"

options = {
  host: "127.0.0.1",
  port: 9292,
  concurrency: 32,
  messages: 20,
  timeout: 15.0
}

OptionParser.new do |opts|
  opts.on("--host HOST") { |v| options[:host] = v }
  opts.on("--port PORT", Integer) { |v| options[:port] = v }
  opts.on("-c", "--concurrency N", Integer) { |v| options[:concurrency] = v }
  opts.on("-m", "--messages N", Integer) { |v| options[:messages] = v }
  opts.on("--timeout SEC", Float) { |v| options[:timeout] = v }
end.parse!

host = options[:host]
port = options[:port]
concurrency = options[:concurrency]
messages = options[:messages]

def percentile(sorted, pct)
  return 0.0 if sorted.empty?

  sorted[((sorted.length - 1) * pct).round]
end

wall_t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
rtts_ms = []
rtts_mutex = Mutex.new
errors = []
errors_mutex = Mutex.new

threads = concurrency.times.map do |cid|
  Thread.new do
    sock = nil
    begin
      sock = TCPSocket.new(host, port)
      sock.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_NODELAY, 1)

      ws_key = ["ferrox-ws-#{cid}"].pack("m0")
      expected_accept = [Digest::SHA1.digest("#{ws_key}#{RealtimeHub::WS_GUID}")].pack("m0")

      sock.write(
        "GET /ws HTTP/1.1\r\n" \
        "Host: #{host}:#{port}\r\n" \
        "Upgrade: websocket\r\n" \
        "Connection: Upgrade\r\n" \
        "Sec-WebSocket-Key: #{ws_key}\r\n" \
        "Sec-WebSocket-Version: 13\r\n" \
        "\r\n"
      )

      hdr_lines = []
      while (line = sock.gets("\r\n"))
        hdr_lines << line
        break if line == "\r\n"
      end
      status_line = hdr_lines.first.to_s
      raise "Handshake failed: #{status_line.inspect}" unless status_line.include?("101")

      unless hdr_lines.any? { |l| l.downcase.start_with?("sec-websocket-accept:") && l.include?(expected_accept) }
        raise "Missing valid Sec-WebSocket-Accept header"
      end

      local_rtts = []
      messages.times do |mid|
        msg = "ping-#{cid}-#{mid}"
        t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        sock.write(RealtimeHub::WsCodec.encode_frame(msg, opcode: 0x1, masked: true))
        frame = RealtimeHub::WsCodec.read_frame(sock)
        raise "Unexpected EOF on read" unless frame

        opcode, payload, masked = frame
        raise "Expected unmasked server frame" if masked
        raise "Expected text opcode 1, got #{opcode}" unless opcode == 0x1
        raise "Echo mismatch: expected #{msg.inspect}, got #{payload.inspect}" unless payload == msg

        local_rtts << (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000.0
      end

      # Clean WebSocket Close handshake
      sock.write(RealtimeHub::WsCodec.encode_frame("", opcode: 0x8, masked: true))
      RealtimeHub::WsCodec.read_frame(sock)

      rtts_mutex.synchronize { rtts_ms.concat(local_rtts) }
    rescue StandardError => e
      errors_mutex.synchronize { errors << "client #{cid}: #{e.class}: #{e.message}" }
    ensure
      sock&.close
    end
  end
end

threads.each(&:join)
wall_s = Process.clock_gettime(Process::CLOCK_MONOTONIC) - wall_t0
sorted = rtts_ms.sort
total_msgs = rtts_ms.size

summary = {
  concurrency: concurrency,
  messages_per_client: messages,
  total_round_trips: total_msgs,
  expected_round_trips: concurrency * messages,
  errors: errors.size,
  sample_error: errors.first,
  wall_ms: (wall_s * 1000.0).round(2),
  msgs_per_sec: (total_msgs / wall_s).round(1),
  rtt_p50_ms: percentile(sorted, 0.50).round(3),
  rtt_p99_ms: percentile(sorted, 0.99).round(3)
}

puts JSON.pretty_generate(summary)
exit(errors.empty? && total_msgs == concurrency * messages ? 0 : 1)
