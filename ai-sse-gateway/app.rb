# frozen_string_literal: true

require "json"
require "digest"

module AiSseGateway
  ALLOWED_ORIGINS = (1..500).map { |i| "https://tenant-#{i}.example.com".freeze }.freeze

  MODEL_CATALOG = {
    gateway: "ferrox-ai-sse-gateway",
    version: "0.2.0",
    models: [
      { id: "fx-reasoner-70b", context_window: 131_072, max_output: 8192, latency_tier: "standard", status: "ready" },
      { id: "fx-coder-32b", context_window: 65_536, max_output: 16_384, latency_tier: "fast", status: "ready" },
      { id: "fx-flash-8b", context_window: 32_768, max_output: 4096, latency_tier: "ultra-low", status: "ready" }
    ],
    routing_policy: {
      pre_rack_cors_origins: ALLOWED_ORIGINS.size,
      scheduler: "fiber",
      cache_shards: 32,
      streaming: "sse+http2"
    },
    padding: ("ferrox-ractor-shared-cache-entry-" * 40)
  }.freeze

  MODEL_CATALOG_JSON = JSON.generate(MODEL_CATALOG).b.freeze

  # In-process fallback cache for single/multi-process servers (e.g. Puma) when Ferrox::CacheStore is not used.
  class LocalCache
    def initialize
      @mutex = Mutex.new
      @entries = {}
    end

    def fetch(key, expires_in: nil, raw: false)
      now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      cached = @mutex.synchronize do
        entry = @entries[key]
        if entry && (entry[:expires_at].nil? || entry[:expires_at] > now)
          entry[:value]
        end
      end
      return cached unless cached.nil?

      return nil unless block_given?

      value = yield
      expires_at = expires_in ? now + expires_in.to_f : nil
      @mutex.synchronize do
        @entries[key] = { value: value, expires_at: expires_at }
      end
      value
    end
  end

  # Rack 3 streaming Enumerable body compatible with both Ferrox::Scheduler Fibers and Puma threads.
  class SseStreamBody
    def initialize(tokens: 20, delay_ms: 25)
      @tokens = tokens
      @delay_s = delay_ms / 1000.0
    end

    def each
      @tokens.times do |i|
        ts = Process.clock_gettime(Process::CLOCK_MONOTONIC).round(6)
        yield "data: {\"index\":#{i},\"token\":\"tok_#{i}\",\"ts\":#{ts}}\n\n"
        sleep(@delay_s) if @delay_s.positive? && i + 1 < @tokens
      end
      yield "data: [DONE]\n\n"
    end

    def close
      nil
    end
  end

  # Pure-Ruby, 100% Ractor-safe Rack 3 AI/API gateway app.
  class App
    HTML_HEADERS = { "content-type" => "text/html; charset=utf-8" }.freeze
    JSON_HEADERS = { "content-type" => "application/json; charset=utf-8" }.freeze
    SSE_HEADERS = {
      "content-type" => "text/event-stream; charset=utf-8",
      "cache-control" => "no-cache"
    }.freeze
    EMPTY_HEADERS = {}.freeze

    DASHBOARD_HTML = <<~'HTML'.freeze
      <!doctype html>
      <html lang="en">
      <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <title>Ferrox AI SSE Gateway</title>
        <link rel="icon" href="data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 100 100'><text y='.9em' font-size='90'>⚡</text></svg>">
        <style>
          :root { color-scheme: dark; --bg: #0b0f17; --card: #131a26; --border: #243044; --text: #e6edf7; --muted: #93a4bd; --accent: #f97316; --ok: #22c55e; }
          * { box-sizing: border-box; }
          body { margin: 0; font-family: ui-sans-serif, system-ui, -apple-system, sans-serif; background: var(--bg); color: var(--text); padding: 2rem; line-height: 1.5; }
          .wrap { max-width: 880px; margin: 0 auto; }
          h1 { margin: 0 0 .25rem; font-size: 1.75rem; }
          .sub { color: var(--muted); margin-bottom: 1.5rem; }
          .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(190px, 1fr)); gap: .75rem; margin-bottom: 1.5rem; }
          .card { background: var(--card); border: 1px solid var(--border); border-radius: 10px; padding: 1rem; }
          .label { font-size: .75rem; text-transform: uppercase; letter-spacing: .06em; color: var(--muted); }
          .val { font-size: 1.1rem; font-weight: 600; margin-top: .25rem; font-family: ui-monospace, monospace; }
          .actions { display: flex; flex-wrap: wrap; gap: .6rem; margin-bottom: 1rem; }
          button { background: var(--accent); color: #090d14; border: 0; border-radius: 8px; padding: .55rem .95rem; font-weight: 600; cursor: pointer; }
          button.sec { background: #1e293b; color: var(--text); border: 1px solid var(--border); }
          pre { background: #070a10; border: 1px solid var(--border); border-radius: 10px; padding: 1rem; min-height: 220px; max-height: 420px; overflow: auto; font-size: .88rem; }
          .ok { color: var(--ok); }
        </style>
      </head>
      <body>
        <div class="wrap">
          <h1>Ferrox AI SSE Gateway</h1>
          <div class="sub">Ruby 4.0 Ractor-native Rack 3 &middot; Pre-Rack Rust CORS &middot; Shared Rust Cache &middot; Native HTTP/2 (rustls)</div>
          <div class="grid">
            <div class="card"><div class="label">Server</div><div class="val" id="srv">loading...</div></div>
            <div class="card"><div class="label">Protocol</div><div class="val" id="proto">loading...</div></div>
            <div class="card"><div class="label">Ruby + YJIT</div><div class="val" id="ruby">loading...</div></div>
            <div class="card"><div class="label">Cache Backend</div><div class="val" id="cache">loading...</div></div>
          </div>
          <div class="actions">
            <button onclick="streamSse()">Stream SSE (/v1/chat/stream)</button>
            <button class="sec" onclick="hit('/v1/compute?work=150')">CPU Compute (/v1/compute)</button>
            <button class="sec" onclick="hit('/v1/cache/hot')">Shared Cache (/v1/cache/hot)</button>
            <button class="sec" onclick="hit('/health')">Health (/health)</button>
          </div>
          <pre id="out">Click a button above to test live endpoints...</pre>
        </div>
        <script>
          const out = document.getElementById('out');
          fetch('/health').then(r => r.json()).then(d => {
            document.getElementById('srv').textContent = d.server + ' (' + d.mode + ')';
            document.getElementById('proto').textContent = d.protocol;
            document.getElementById('ruby').textContent = d.ruby + (d.yjit ? ' +YJIT' : '');
            document.getElementById('cache').textContent = d.cache_backend;
          });
          async function hit(path) {
            const t0 = performance.now();
            const res = await fetch(path);
            const txt = await res.text();
            const ms = (performance.now() - t0).toFixed(2);
            out.textContent = `GET ${path} -> ${res.status} (${ms} ms)\n\n${txt}`;
          }
          function streamSse() {
            out.textContent = 'Connecting to /v1/chat/stream?tokens=20&delay_ms=25 ...\n';
            const t0 = performance.now();
            const es = new EventSource('/v1/chat/stream?tokens=20&delay_ms=25');
            es.onmessage = (e) => {
              const ms = (performance.now() - t0).toFixed(1);
              out.textContent += `[+${ms}ms] ${e.data}\n`;
              out.scrollTop = out.scrollHeight;
              if (e.data === '[DONE]') es.close();
            };
            es.onerror = () => { out.textContent += '[stream closed]\n'; es.close(); };
          }
        </script>
      </body>
      </html>
    HTML

    def self.build
      use_ferrox_cache = ENV["CACHE_BACKEND"] == "ferrox"
      if use_ferrox_cache
        require "ferrox"
        cache = Ferrox::CacheStore.new(max_entries: 10_000)
        cache_name = "ferrox-rust-rwlock"
      else
        cache = LocalCache.new
        cache_name = "ruby-mutex-hash"
      end

      # Pre-warm the "hot" key once at boot so benchmarks test read path immediately.
      cache.fetch("hot", expires_in: 3600, raw: true) { MODEL_CATALOG_JSON }

      new(
        cache: cache,
        cache_name: cache_name,
        server_label: ENV.fetch("SERVER_NAME", use_ferrox_cache ? "ferrox" : "rack"),
        mode_label: ENV.fetch("SERVER_MODE", "ractor"),
        ractor_shareable: use_ferrox_cache
      )
    end

    def initialize(cache:, cache_name:, server_label:, mode_label:, ractor_shareable: false)
      @cache = cache
      @cache_name = cache_name.freeze
      @server_label = server_label.freeze
      @mode_label = mode_label.freeze
      @yjit_enabled = !!(defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled?)
      if ractor_shareable
        freeze
        Ractor.make_shareable(self)
      end
    end

    def call(env)
      path = env["PATH_INFO"] || "/"
      method = env["REQUEST_METHOD"] || "GET"

      if method == "OPTIONS" && path.start_with?("/v1/")
        return [204, EMPTY_HEADERS.dup, []]
      end

      case path
      when "/"
        [200, HTML_HEADERS.dup, [DASHBOARD_HTML]]
      when "/health"
        payload = JSON.generate(
          status: "ok",
          server: @server_label,
          mode: @mode_label,
          cache_backend: @cache_name,
          ruby: RUBY_VERSION,
          yjit: @yjit_enabled,
          protocol: env["SERVER_PROTOCOL"],
          pid: Process.pid
        )
        [200, JSON_HEADERS.dup, [payload]]
      when "/v1/chat/stream"
        query = env["QUERY_STRING"].to_s
        tokens = extract_int_param(query, "tokens", 20, 1..500)
        delay_ms = extract_int_param(query, "delay_ms", 25, 0..1000)
        [200, SSE_HEADERS.dup, SseStreamBody.new(tokens: tokens, delay_ms: delay_ms)]
      when "/v1/compute"
        query = env["QUERY_STRING"].to_s
        work = extract_int_param(query, "work", 150, 1..10_000)
        digest = run_cpu_work(work)
        [200, JSON_HEADERS.dup, [JSON.generate(work: work, digest: digest)]]
      when "/v1/cache/hot"
        json = @cache.fetch("hot", expires_in: 3600, raw: true) { MODEL_CATALOG_JSON }
        [200, JSON_HEADERS.dup, [json]]
      else
        if path.start_with?("/v1/cache/")
          key = path.delete_prefix("/v1/cache/")
          json = @cache.fetch(key, expires_in: 300, raw: true) do
            JSON.generate(key: key, generated_at: Process.clock_gettime(Process::CLOCK_MONOTONIC), cache: @cache_name)
          end
          [200, JSON_HEADERS.dup, [json]]
        else
          [404, JSON_HEADERS.dup, ['{"error":"not_found"}']]
        end
      end
    end

    private

    def run_cpu_work(iterations)
      acc = +"ferrox-compute-seed"
      score = 0
      i = 0
      while i < iterations
        acc = Digest::SHA256.hexdigest("#{acc}:#{i}")
        score = (score + acc.getbyte(0) * (i + 1)) & 0x7fff_ffff
        i += 1
      end
      "#{acc[0, 16]}:#{score}"
    end

    def extract_int_param(query, name, default, range)
      return default if query.empty?

      m = query.match(/(?:\A|&)#{name}=(\d+)/)
      return default unless m

      val = m[1].to_i
      return range.min if val < range.min
      return range.max if val > range.max

      val
    end
  end
end

if defined?(Ractor) && AiSseGateway::ALLOWED_ORIGINS
  Ractor.make_shareable(AiSseGateway::MODEL_CATALOG)
  Ractor.make_shareable(AiSseGateway::App::HTML_HEADERS)
  Ractor.make_shareable(AiSseGateway::App::JSON_HEADERS)
  Ractor.make_shareable(AiSseGateway::App::SSE_HEADERS)
  Ractor.make_shareable(AiSseGateway::App::EMPTY_HEADERS)
end
