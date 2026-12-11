# Local Apple Silicon Shootout Results (`Ferrox 0.2.0` vs `Kino 0.8.0` vs `Puma 8.2.0`)

Executed on **2026-12-11** on macOS Apple Silicon (`arm64-darwin25`) running **Ruby `4.0.10 +YJIT`**, Rack 3, `wrk -t8 -c64 -d5s --timeout 10s --latency` (1s warmup), and [`realtime-hub/ws_bench.rb`](../realtime-hub/ws_bench.rb) (`32` concurrent WebSocket clients × `20` echo messages = `640` round-trips). Memory is measured across the full process tree (`ps -eo pid=,ppid=,rss=`).

*(Note: Another background CI/spec suite was active on the workstation during these runs; all servers within each app were run back-to-back under those same host conditions with 0 HTTP errors and 0 WebSocket errors.)*

---

## 1. [`rails-saas-catalog`](../rails-saas-catalog/README.md) — Edge Rails `8.2.0.alpha` + SQLite WAL + `Ferrox::CacheStore`

| Server | `GET /health` | `GET /api/products` (SQLite) | `GET /api/products/featured` | Process Tree RSS |
|---|---:|---:|---:|---:|
| **`Ferrox 0.2 :ractor (8w)` + `Ferrox::CacheStore`** | **12,576.4 req/s**<br>`p99 24.20ms` | 2,106.1 req/s<br>`p99 104.38ms` | **8,087.2 req/s**<br>`p99 53.43ms` | **131.6 MB** |
| **`Ferrox 0.2 :ractor (8w, direct)`** (`:null_store`) | 8,704.7 req/s<br>`p99 57.92ms` | **2,417.0 req/s**<br>`p99 34.73ms` | 1,902.9 req/s<br>`p99 91.73ms` | **106.0 MB** |
| `Kino 0.8 :ractor (8x1)` (`:null_store`) | 8,160.1 req/s<br>`p99 33.10ms` | 1,199.4 req/s<br>`p99 196.71ms` | 1,453.0 req/s<br>`p99 129.09ms` | 92.7 MB |
| `Puma 8.2 cluster (8w × 5t, :memory_store)` | 21,041.2 req/s<br>`p99 30.71ms` | 7,234.9 req/s<br>`p99 88.60ms` | 14,879.9 req/s<br>`p99 69.40ms` | 563.2 MB |

- **Highlights**:
  - `Ferrox::CacheStore` shares one 32-shard Rust `RwLock` cache across all 8 Ractors, beating `Kino 0.8 :ractor` by **5.57×** on `/api/products/featured` while using **4.28× less RAM** than `Puma 8.2 cluster` (where each worker duplicates `:memory_store`).
  - Even without caching (`:null_store`), `Ferrox :ractor` outperforms `Kino 0.8 :ractor` by **2.02×** on live SQLite queries (`/api/products`, with **5.66× lower p99**).

---

## 2. [`mixed-ssr-bff`](../mixed-ssr-bff/README.md) — Parallel Pure-Ruby SSR CPU + 20 ms Upstream Async I/O

| Server | `GET /api/fast` | `GET /ssr/article` (SSR) | `GET /bff/dashboard?io_ms=20` | Process Tree RSS |
|---|---:|---:|---:|---:|
| **`Ferrox 0.2 :ractor (8w, fiber)`** | 69,929.6 req/s<br>`p99 27.23ms` | 12,756.9 req/s<br>`p99 80.31ms` | **2,824.4 req/s**<br>`p50 21.48ms · p99 33.49ms` | **42.8 MB** |
| `Kino 0.8 :ractor (8x1)` | **71,469.7 req/s**<br>`p99 23.30ms` | 14,618.5 req/s<br>`p99 48.20ms` | 355.7 req/s<br>`p50 173.47ms · p99 272.64ms` | 38.0 MB |
| `Kino 0.8 :ractor (8x8)` (64 OS threads) | 50,715.5 req/s<br>`p99 25.77ms` | 16,102.4 req/s<br>`p99 24.93ms` | 2,670.7 req/s<br>`p50 22.66ms · p99 39.47ms` | 96.5 MB |
| `Puma 8.2 single (1w × 16t)` | 14,044.6 req/s<br>`p99 24.05ms` | 7,400.3 req/s<br>`p99 28.17ms` | 681.9 req/s<br>`p50 92.88ms · p99 107.93ms` | 37.1 MB |
| `Puma 8.2 cluster (8w × 8t)` (64 OS threads) | 63,466.7 req/s<br>`p99 25.43ms` | **33,029.1 req/s**<br>`p99 52.93ms` | 1,530.8 req/s<br>`p50 34.36ms · p99 186.57ms` | 256.6 MB |

- **Highlights**:
  - Out of the box (`Ferrox::Scheduler`), Ferrox handles all 64 concurrent `20 ms` I/O waits on `/bff/dashboard` inside lightweight non-blocking Fibers: **7.94× faster** than default `Kino 0.8 (8x1)`, **4.14× faster** than `Puma single (1x16)`, and **1.85× faster** (`5.57× lower p99`) than `Puma cluster (8x8)` — even beating `Kino (8x8)` (`64` OS threads) while using **2.25× less RAM than Kino (8x8)** and **6.0× less RAM than Puma cluster**.

---

## 3. [`realtime-hub`](../realtime-hub/README.md) — 256 KB Zero-Copy `sendfile(2)` + 32 Concurrent WebSockets + HTTP/2

| Server | `GET /assets/bundle.bin` (256 KB) | WebSocket `/ws` (`32 × 20 = 640` echo) | Process Tree RSS |
|---|---:|---:|---:|
| **`Ferrox 0.2 :ractor (8w)`** | **17,973.4 req/s (4.39 GB/s)**<br>`p99 24.54ms` | **13,763.1 msg/s** (640/640 ok)<br>`rtt p50=0.638ms · p99=8.325ms` | **30.4 MB** |
| `Kino 0.8 :ractor (8x8)` | 5,782.3 req/s (1.41 GB/s)<br>`p99 43.82ms` | 5,511.4 msg/s (640/640 ok)<br>`rtt p50=1.868ms · p99=18.658ms` | 232.8 MB |
| `Puma 8.2 cluster (8w × 8t)` | 14,082.6 req/s (3.44 GB/s)<br>`p99 49.67ms` | **26,090.5 msg/s** (640/640 ok)<br>`rtt p50=0.556ms · p99=4.540ms` | 1,204.1 MB |

- **Native `rustls` HTTPS + HTTP/2 (`h2`) verification**: `curl --http2` against `Ferrox 0.2 :ractor (8w)` verified `HTTP/2 200` on `/health` and exact `262,144`-byte (`2:200:262144`) transfer on `/assets/bundle.bin`.
- **Highlights**:
  - On 256 KB static file delivery (`#to_path`), Ferrox's zero-copy `sendfile(2)` hits **4.39 GB/s** — **3.11× faster than Kino 0.8** and **1.28× faster than Puma 8.2 cluster** (`2.02× lower p99`).
  - On `rack.hijack` WebSockets, Ferrox passes the real client socket fd directly (`13,763 msg/s`, `p50 0.638 ms`, **2.50× faster than Kino 0.8** which bridges hijacked fds through a `UNIXSocket` copy), while using **7.7× less RAM than Kino (8x8)** and **39.6× less RAM than Puma cluster (30.4 MB vs 1,204.1 MB)**!
