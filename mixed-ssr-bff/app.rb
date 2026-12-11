# frozen_string_literal: true

require "json"

module MixedSsrBff
  MARKDOWN_SECTIONS = [
    ["Ferrox Runtime Overview", "Ruby 4.0 **Ractor-native** execution removes the *Global VM Lock* while preserving clean Rack 3 semantics."],
    ["Per-Ractor Fiber Scheduler", "Each worker Ractor owns a lightweight **non-blocking Fiber** scheduler driven directly by `mio` timers and I/O."],
    ["Zero-Copy & Pre-Rack Filters", "Rust handles **HTTP/1.1**, **HTTP/2 ALPN**, **TLS 1.3**, and **CORS preflights** before Ruby objects are allocated."],
    ["Mixed SSR + Async Workloads", "Heavy HTML rendering runs in true **parallel CPU cores** without stalling upstream API waits or SSE streams."]
  ].map { |t, b| [t.freeze, b.freeze].freeze }.freeze

  HTML_HEAD = +"<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>Ferrox Mixed SSR</title></head><body><main><article>"
  HTML_HEAD.freeze
  HTML_TAIL = "</article></main></body></html>".freeze

  # Minimal pure-Ruby SSR Markdown-to-HTML renderer (Ractor-safe, low-allocation buffer style).
  def self.render_article_html(repeats: 6)
    buf = +""
    buf << HTML_HEAD
    buf << "<h1>Production Architecture Report</h1>"
    repeats.times do |r|
      MARKDOWN_SECTIONS.each_with_index do |(title, body), idx|
        buf << "<section data-idx=\"#{r}-#{idx}\"><h2>#{title}</h2><p>"
        # Lightweight inline emphasis formatting without creating excessive arrays
        formatted = body.gsub(/\*\*([^*]+)\*\*/, '<strong>\1</strong>')
                        .gsub(/\*([^*]+)\*/, '<em>\1</em>')
                        .gsub(/`([^`]+)`/, '<code>\1</code>')
        buf << formatted
        buf << "</p><ul><li>Worker isolation: Ractor</li><li>Protocol: Rack 3</li><li>YJIT: active</li></ul></section>"
      end
    end
    buf << HTML_TAIL
    buf
  end

  class App
    JSON_HEADERS = { "content-type" => "application/json; charset=utf-8" }.freeze
    HTML_HEADERS = { "content-type" => "text/html; charset=utf-8" }.freeze

    def initialize(server_label: ENV.fetch("SERVER_NAME", "ferrox"))
      @server_label = server_label.freeze
      @yjit = !!(defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled?)
      freeze
      Ractor.make_shareable(self) if defined?(Ractor)
    end

    def call(env)
      case env["PATH_INFO"] || "/"
      when "/health"
        [200, JSON_HEADERS.dup, [JSON.generate(status: "ok", server: @server_label, ruby: RUBY_VERSION, yjit: @yjit, pid: Process.pid)]]
      when "/api/fast"
        [200, JSON_HEADERS.dup, ['{"ok":true,"service":"mixed-ssr-bff"}']]
      when "/ssr/article"
        repeats = extract_int(env["QUERY_STRING"].to_s, "repeats", 6, 1..40)
        html = MixedSsrBff.render_article_html(repeats: repeats)
        [200, HTML_HEADERS.dup, [html]]
      when "/bff/dashboard"
        io_ms = extract_int(env["QUERY_STRING"].to_s, "io_ms", 20, 0..500)
        sleep(io_ms / 1000.0) if io_ms.positive?
        payload = JSON.generate(
          service: "mixed-ssr-bff",
          upstream_wait_ms: io_ms,
          widgets: [
            { id: "revenue", value: 142_850, trend: "+12.4%" },
            { id: "active_users", value: 8_420, trend: "+5.1%" },
            { id: "p99_latency_ms", value: 1.8, status: "healthy" }
          ]
        )
        [200, JSON_HEADERS.dup, [payload]]
      else
        [404, JSON_HEADERS.dup, ['{"error":"not_found"}']]
      end
    end

    private

    def extract_int(query, name, default, range)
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

if defined?(Ractor)
  Ractor.make_shareable(MixedSsrBff::MARKDOWN_SECTIONS)
  Ractor.make_shareable(MixedSsrBff::HTML_HEAD)
  Ractor.make_shareable(MixedSsrBff::HTML_TAIL)
  Ractor.make_shareable(MixedSsrBff::App::JSON_HEADERS)
  Ractor.make_shareable(MixedSsrBff::App::HTML_HEADERS)
end
