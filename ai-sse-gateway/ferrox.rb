# frozen_string_literal: true

host ENV.fetch("HOST", "0.0.0.0")
port Integer(ENV.fetch("PORT", "8080"))
workers Integer(ENV.fetch("WORKERS", "8"))
mode ENV.fetch("MODE", "ractor").to_sym
fiber_scheduler ENV.fetch("FIBER_SCHEDULER", "true") != "false"

max_connections Integer(ENV.fetch("MAX_CONNECTIONS", "4096"))
queue_depth Integer(ENV.fetch("QUEUE_DEPTH", "4096"))
keepalive_timeout Float(ENV.fetch("KEEPALIVE_TIMEOUT", "60.0"))
request_timeout Float(ENV.fetch("REQUEST_TIMEOUT", "60.0"))

if ENV["TLS_CERT"] && !ENV["TLS_CERT"].empty? && ENV["TLS_KEY"] && !ENV["TLS_KEY"].empty?
  tls cert: ENV["TLS_CERT"], key: ENV["TLS_KEY"]
end

cors(
  origins: (1..500).map { |i| "https://tenant-#{i}.example.com" },
  paths: ["/v1/*"],
  methods: %w[GET POST OPTIONS],
  headers: :any,
  max_age: 600
)
