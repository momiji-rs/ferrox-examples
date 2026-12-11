# Ferrox Examples

Showcase applications and reproducible cloud/VPS benchmarks for [**Ferrox**](https://github.com/momiji-rs/ferrox) — a Ruby 4.0+ Ractor-native Rack 3 HTTP/1.1 & HTTP/2 (`h2`/`h2c` ALPN) server backed by Rust (`mio` + `httparse` + `fluke-hpack` + `rustls` + `mimalloc`).

[![Ferrox Gem](https://img.shields.io/gem/v/ferrox?logo=rubygems&color=e9573f)](https://rubygems.org/gems/ferrox)
[![Ruby](https://img.shields.io/badge/ruby-%3E%3D%204.0-CC342D?logo=ruby&logoColor=white)](https://www.ruby-lang.org/)
[![License: MIT](https://img.shields.io/github/license/momiji-rs/ferrox-examples?color=blue)](LICENSE.txt)

---

## Showcase Lineup

This repository focuses on real-world workloads where Ruby 4.0 Ractors and Ferrox's Rust I/O + shared-memory architecture unlock measurable wins in throughput, p99 latency, and memory efficiency:

| Example | Focus Areas | Why Ractor + Ferrox Shines |
|---|---|---|
| `ai-sse-gateway` | **HTTP/2 + SSE Streaming + Per-Ractor Fiber Scheduler + Pre-Rack CORS** | Holds hundreds of concurrent SSE streams in lightweight Fibers across all CPU cores while handling CPU-bound auth/rate-limiting and 500-origin CORS preflights in Rust at minimal RSS. |
| `rails-saas-catalog` | **Edge Rails 8.2 + `Ferrox::CacheStore` + Same-RAM-Budget Shootout** | Shares one 32-shard Rust `RwLock` in-memory cache across all worker Ractors (zero IPC/Redis hop, 1x RAM instead of Nx worker copies) — ideal under tight 256 MB / 512 MB VPS memory limits. |
| `mixed-ssr-bff` | **Parallel Ruby CPU (SSR / Markdown / JSON) + Async I/O** | Escapes Ruby's GVL so heavy SSR/serialization endpoints do not stall lightweight API or upstream I/O requests on p99 latency. |
| `realtime-hub` | **WebSockets (`rack.hijack`) + Zero-Copy `sendfile(2)` + Native `rustls` TLS** | Single-process HTTPS/HTTP/2/WebSocket/static-file deployment without an external reverse proxy sidecar. |

---

## Requirements

- **Ruby `>= 4.0`** (with `--yjit` recommended)
- **`ferrox ~> 0.2`** (precompiled native gems are published for Linux glibc/Alpine `musl` x86_64 & aarch64 and macOS arm64 & x86_64 — no Rust toolchain required)

---

## Methodology

Benchmarks in this repository are designed to run both locally and on live cloud VPS instances (e.g. Hetzner Cloud `cax21` / `cpx22`), measuring:
1. **Equal-hardware and equal-RAM-budget shootouts** (`systemd` / cgroup memory caps vs multi-process Puma clusters)
2. **Throughput (`req/s`) and tail latency (`p50` / `p99`)** under mixed CPU + I/O + streaming load
3. **Resident memory (PSS / RSS)** and **cold startup latency**

---

## License

Released under the [MIT License](LICENSE.txt).
