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
| [`ai-sse-gateway`](ai-sse-gateway) | **HTTP/2 + SSE Streaming + Per-Ractor Fiber Scheduler + Pre-Rack CORS** | Holds hundreds of concurrent SSE streams in lightweight Fibers across all CPU cores while handling CPU-bound computation and 500-origin CORS preflights in Rust at minimal RSS. |
| [`rails-saas-catalog`](rails-saas-catalog) | **Edge Rails 8.2 + SQLite WAL + `Ferrox::CacheStore`** | Shares one 32-shard Rust `RwLock` in-memory cache across all worker Ractors (zero IPC/Redis hop, 1× RAM instead of N× worker copies). |
| [`mixed-ssr-bff`](mixed-ssr-bff) | **Parallel Ruby CPU (SSR HTML) + Async Fiber I/O** | Escapes Ruby's GVL for heavy SSR rendering while multiplexing 20 ms upstream API calls in lightweight non-blocking Fibers. |
| [`realtime-hub`](realtime-hub) | **WebSockets (`rack.hijack`) + Zero-Copy `sendfile(2)` + Native `rustls` TLS** | Single-process HTTPS/HTTP/2/WebSocket/static-file deployment passing real TCP fds and zero-copy `sendfile(2)` with no reverse proxy sidecar. |
| [`rails-hello`](rails-hello) | **Edge Rails 8.2 + SQLite Hello-World Baseline** | Baseline Edge Rails 8.2 Ractor benchmark migrated from the main `ferrox` repository, comparing Ferrox `:ractor` / `:threaded`, Kino `0.8`, and Puma `8.2`. |

---

## Requirements

- **Ruby `>= 4.0`** (with `--yjit` recommended)
- **`ferrox ~> 0.2`** (precompiled native gems are published for Linux glibc/Alpine `musl` x86_64 & aarch64 and macOS arm64 & x86_64 — no Rust toolchain required)

---

## Live Cloud Shootout Highlights (Hetzner `ccx33`, 8 Dedicated vCPU, Ruby 4.0 + YJIT)

Full methodology and raw metrics in [**`benchmarks/RESULTS_HETZNER_CCX33.md`**](benchmarks/RESULTS_HETZNER_CCX33.md):

| Benchmark (`ai-sse-gateway`) | `Ferrox :ractor (8w)` | `Puma single (1w × 16t)` | `Puma cluster (8w × 16t)` |
|---|---:|---:|---:|
| **Steady Loaded Memory (Linux PSS)** | **44.37 MB** | 93.40 MB | 700.29 MB (**15.8×**) |
| **Parallel Ruby CPU** (`/v1/compute`) | **9,431.9 req/s** (`p99 10.3ms`) | 1,370.7 req/s | 10,701.0 req/s (`p99 17.6ms`) |
| **Shared Rust Cache JSON** (`/v1/cache/hot`) | **119,528.2 req/s** (`p99 1.96ms`) | 4,736.1 req/s | 46,707.7 req/s |
| **500-Origin CORS Preflight** (`OPTIONS`) | **186,191.4 req/s** (`p99 0.48ms`) | 2,869.6 req/s | 31,645.9 req/s |
| **300 Concurrent SSE Streams** (wall / `p99`) | **618 ms / 568 ms** | 9,198 ms / 9,101 ms | 1,973 ms / 1,890 ms |
| **Native `rustls` HTTPS + HTTP/2 (`h2`)** | **51,166.6 req/s** (`32.95 MB` PSS) | — | — |
| **Cold Startup (`spawn -> 200 /health`)** | **198.82 ms** | — | 339.68 ms |

---

## Local 3-Way Shootout Highlights (`Ferrox` vs `Kino 0.8.0` vs `Puma 8.2.0`)

Apple Silicon (macOS), Ruby `4.0.10 +YJIT` (`wrk -t8 -c64 -d5s`). Full tables in [**`benchmarks/RESULTS_LOCAL_MAC.md`**](benchmarks/RESULTS_LOCAL_MAC.md):

| App & Workload | Ferrox Best (`:ractor` / `hybrid`) | `Kino 0.8 :ractor` | `Puma 8.2 cluster` |
|---|---:|---:|---:|
| **`rails-saas-catalog`**: Rails `/health` | **53,345.8 req/s** (`8p×1w`) | 15,524.7 req/s (`8x1`) | 35,227.5 req/s (`8w×5t`) |
| **`rails-saas-catalog`**: Live SQLite (`/api/products`) | **19,579.3 req/s** (`p99 9.4ms`) | 2,578.8 req/s (`p99 33.4ms`) | 16,222.0 req/s (`p99 10.7ms`) |
| **`rails-saas-catalog`**: Cached Rails API (`/featured`) | **40,130.7 req/s** (`13.7k @ 149MB` `:ractor`) | 2,787.3 req/s (`161.4 MB`) | 26,093.3 req/s (`634.1 MB`) |
| **`rails-hello`**: `/`, `/posts`, `/posts/cached` | **45,124 / 20,314 / 40,726** (`571 MB`) | 4,867 / 1,164 / 2,303 | 24,417 / 12,134 / 12,845 (`928 MB`) |
| **`mixed-ssr-bff`**: `/api/fast` · `/ssr/article` · `/bff/dashboard` | **136.6k · 63.5k · 2,887** (`47.5 MB` `:ractor`) | 119.4k · 36.2k · 2,657 (`8x8`) | 75.6k · 49.0k · 2,304 (`298 MB`) |
| **`realtime-hub`**: 256 KB `sendfile` · 32 WebSockets (`/ws`) | **18,451 (4.51 GB/s) · 17,505 msg/s** | 6,261 · 14,014 msg/s (`271 MB`) | 14,105 · 16,199 msg/s (`1,137 MB`) |

---

## Methodology

Benchmarks in this repository are designed to run both locally and on live cloud VPS instances (e.g. Hetzner Cloud `cax21` / `cpx22`), measuring:
1. **Equal-hardware and equal-RAM-budget shootouts** (`systemd` / cgroup memory caps vs multi-process Puma clusters)
2. **Throughput (`req/s`) and tail latency (`p50` / `p99`)** under mixed CPU + I/O + streaming load
3. **Resident memory (PSS / RSS)** and **cold startup latency**

---

## License

Released under the [MIT License](LICENSE.txt).
