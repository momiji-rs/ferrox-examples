# frozen_string_literal: true

require "digest/sha1"
require "fileutils"
require "json"

module RealtimeHub
  WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
  ASSET_SIZE_BYTES = 262_144 # 256 KiB

  def self.ensure_asset!(dir = File.expand_path("public", __dir__))
    FileUtils.mkdir_p(dir)
    path = File.join(dir, "bundle.bin")
    unless File.exist?(path) && File.size(path) == ASSET_SIZE_BYTES
      chunk = ("ferrox-zero-copy-sendfile-asset-payload-" * 32).b.byteslice(0, 1024)
      File.open(path, "wb") do |f|
        (ASSET_SIZE_BYTES / 1024).times { f.write(chunk) }
      end
    end
    path
  end

  module WsCodec
    module_function

    def read_exact(io, len)
      buf = +""
      buf.force_encoding(Encoding::BINARY)
      while buf.bytesize < len
        chunk = io.read(len - buf.bytesize)
        return nil if chunk.nil? || chunk.empty?

        buf << chunk
      end
      buf
    end

    def read_frame(io)
      hdr = read_exact(io, 2)
      return nil unless hdr

      b0 = hdr.getbyte(0)
      b1 = hdr.getbyte(1)
      opcode = b0 & 0x0f
      masked = (b1 & 0x80) != 0
      len = b1 & 0x7f

      if len == 126
        ext = read_exact(io, 2)
        return nil unless ext

        len = ext.unpack1("n")
      elsif len == 127
        ext = read_exact(io, 8)
        return nil unless ext

        len = ext.unpack1("Q>")
      end

      mask = masked ? read_exact(io, 4) : nil
      return nil if masked && mask.nil?

      payload = len.zero? ? (+"").b : read_exact(io, len)
      return nil unless payload

      if masked
        mbytes = mask.unpack("C4")
        pbytes = payload.unpack("C*")
        pbytes.each_with_index do |byte, i|
          pbytes[i] = byte ^ mbytes[i & 3]
        end
        payload = pbytes.pack("C*")
      end

      [opcode, payload, masked]
    end

    def encode_frame(payload, opcode: 0x1, masked: false)
      raw = payload.b
      len = raw.bytesize
      out = (+"").b
      out << (0x80 | opcode)
      mask_bit = masked ? 0x80 : 0x00

      if len < 126
        out << (mask_bit | len)
      elsif len <= 0xffff
        out << (mask_bit | 126)
        out << [len].pack("n")
      else
        out << (mask_bit | 127)
        out << [len].pack("Q>")
      end

      if masked
        mask = [rand(256), rand(256), rand(256), rand(256)]
        out << mask.pack("C4")
        pbytes = raw.unpack("C*")
        pbytes.each_with_index { |b, i| pbytes[i] = b ^ mask[i & 3] }
        out << pbytes.pack("C*")
      else
        out << raw
      end
      out
    end
  end

  # Rack 3 static file body supporting both #to_path (zero-copy sendfile on Ferrox) and #each fallback.
  class StaticFileBody
    def initialize(path)
      @path = path
    end

    def to_path = @path

    def each
      File.open(@path, "rb") do |f|
        while (chunk = f.read(65_536))
          yield chunk
        end
      end
    end

    def close = nil
  end

  class App
    JSON_HEADERS = { "content-type" => "application/json; charset=utf-8" }.freeze
    HTML_HEADERS = { "content-type" => "text/html; charset=utf-8" }.freeze
    BIN_HEADERS = {
      "content-type" => "application/octet-stream",
      "content-length" => ASSET_SIZE_BYTES.to_s
    }.freeze

    INDEX_HTML = <<~'HTML'.freeze
      <!doctype html>
      <html lang="en">
      <head>
        <meta charset="utf-8">
        <title>Ferrox Realtime Hub</title>
        <link rel="icon" href="data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 100 100'><text y='.9em' font-size='90'>⚡</text></svg>">
        <style>
          body { font-family: system-ui, sans-serif; background: #0b0f17; color: #e6edf7; padding: 2rem; }
          pre { background: #131a26; padding: 1rem; border-radius: 8px; }
        </style>
      </head>
      <body>
        <h1>Ferrox Realtime Hub</h1>
        <p>WebSockets (<code>/ws</code>), Zero-Copy 256 KB <code>sendfile(2)</code> (<code>/assets/bundle.bin</code>), Native <code>rustls</code> HTTP/2.</p>
        <pre id="out">Connecting WebSocket...</pre>
        <script>
          const out = document.getElementById('out');
          const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
          const ws = new WebSocket(`${proto}//${location.host}/ws`);
          ws.onopen = () => { out.textContent = 'Connected! Sending ping...\n'; ws.send('hello ferrox'); };
          ws.onmessage = (e) => { out.textContent += `Echo: ${e.data}\n`; };
        </script>
      </body>
      </html>
    HTML

    def initialize(asset_path:, server_label: ENV.fetch("SERVER_NAME", "ferrox"))
      @asset_path = asset_path.freeze
      @server_label = server_label.freeze
      @yjit = !!(defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled?)
      freeze
      Ractor.make_shareable(self) if defined?(Ractor)
    end

    def call(env)
      case env["PATH_INFO"] || "/"
      when "/"
        [200, HTML_HEADERS.dup, [INDEX_HTML]]
      when "/health"
        payload = JSON.generate(
          status: "ok",
          server: @server_label,
          protocol: env["SERVER_PROTOCOL"],
          ruby: RUBY_VERSION,
          yjit: @yjit,
          pid: Process.pid
        )
        [200, JSON_HEADERS.dup, [payload]]
      when "/assets/bundle.bin"
        [200, BIN_HEADERS.dup, StaticFileBody.new(@asset_path)]
      when "/ws"
        handle_websocket(env)
      else
        [404, JSON_HEADERS.dup, ['{"error":"not_found"}']]
      end
    end

    private

    def handle_websocket(env)
      hijack = env["rack.hijack"]
      unless hijack
        return [426, JSON_HEADERS.dup, ['{"error":"websocket_requires_http11_hijack"}']]
      end

      ws_key = env["HTTP_SEC_WEBSOCKET_KEY"].to_s
      accept = [Digest::SHA1.digest("#{ws_key}#{WS_GUID}")].pack("m0")
      io = hijack.call
      io.write(
        "HTTP/1.1 101 Switching Protocols\r\n" \
        "Upgrade: websocket\r\n" \
        "Connection: Upgrade\r\n" \
        "Sec-WebSocket-Accept: #{accept}\r\n" \
        "\r\n"
      )

      # Hand connection to a dedicated I/O thread so the worker Ractor/thread immediately accepts next request.
      Thread.new(io) do |sock|
        begin
          while (frame = WsCodec.read_frame(sock))
            opcode, payload, = frame
            case opcode
            when 0x8
              sock.write(WsCodec.encode_frame("", opcode: 0x8, masked: false))
              break
            when 0x1, 0x2
              sock.write(WsCodec.encode_frame(payload, opcode: opcode, masked: false))
            when 0x9
              sock.write(WsCodec.encode_frame(payload, opcode: 0xA, masked: false))
            end
          end
        rescue StandardError
          nil
        ensure
          sock.close unless sock.closed?
        end
      end

      [101, {}.freeze, []]
    end
  end
end

if defined?(Ractor)
  Ractor.make_shareable(RealtimeHub::WS_GUID)
  Ractor.make_shareable(RealtimeHub::App::JSON_HEADERS)
  Ractor.make_shareable(RealtimeHub::App::HTML_HEADERS)
  Ractor.make_shareable(RealtimeHub::App::BIN_HEADERS)
end
