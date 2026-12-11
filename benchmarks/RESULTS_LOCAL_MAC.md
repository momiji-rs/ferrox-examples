# Local Apple Silicon Shootout Results (`Ferrox` vs `Kino 0.8.0` vs `Puma 8.2.0`)

Executed on **2026-12-11** on macOS Apple Silicon (`arm64-darwin25`) running **Ruby `4.0.10 +YJIT`**, Rack 3, `wrk -t8 -c64 -d5s --timeout 10s --latency`, and [`realtime-hub/ws_bench.rb`](../realtime-hub/ws_bench.rb) (`32` concurrent WebSocket clients × `20` echo messages = `640` round-trips). Memory is measured across the full process tree (`ps -eo pid=,ppid=,rss=`).

Results below were recorded against the upgraded Ferrox runtime featuring:
- **Fused Fiber Fast-Path** + **O(1) `@min_deadline` `Ferrox::Scheduler`**
- **Pooled `Hijack` objects**
- **Hybrid Multi-Process Cluster (`processes: N`)** with shared listener fd & self-balancing `accept()` fairness (8/8 exact connection distribution verified across 64 keep-alive sockets)

Zero HTTP errors and zero WebSocket errors across every run.

---

## 1. [`rails-saas-catalog`](../rails-saas-catalog/README.md) — Edge Rails `8.2.0.alpha` + SQLite WAL + `Ferrox::CacheStore` (2s Warmup)

| Server | `GET /health` | `GET /api/products` (SQLite) | `GET /api/products/featured` | Process Tree RSS |
|---|---:|---:|---:|---:|
| **`Ferrox hybrid (8p × 1w, fiber)` + `Ferrox::CacheStore`** | **53,345.8 req/s**<br>`p50 827µs · p99 7.30ms` | **19,579.3 req/s**<br>`p50 2.67ms · p99 9.40ms` | **40,130.7 req/s**<br>`p50 1.18ms · p99 8.21ms` | 764.4 MB |
| **`Ferrox :ractor (8w)` + `Ferrox::CacheStore`** | 18,287.9 req/s<br>`p50 3.39ms · p99 5.40ms` | 2,547.2 req/s<br>`p50 24.86ms · p99 31.16ms` | 13,688.1 req/s<br>`p50 4.64ms · p99 8.64ms` | **148.9 MB** |
| **`Ferrox :ractor (8w, direct)`** (`:null_store`) | 20,345.2 req/s<br>`p50 2.67ms · p99 7.24ms` | 2,880.3 req/s<br>`p50 22.08ms · p99 29.53ms` | 2,701.6 req/s<br>`p50 21.03ms · p99 151.29ms` | **140.4 MB** |
| `Kino 0.8 :ractor (8x1)` (`:null_store`) | 15,524.7 req/s<br>`p50 3.53ms · p99 9.02ms` | 2,578.8 req/s<br>`p50 24.27ms · p99 33.36ms` | 2,787.3 req/s<br>`p50 22.33ms · p99 34.26ms` | 161.4 MB |
| `Puma 8.2 cluster (8w × 5t, :memory_store)` | 35,227.5 req/s<br>`p50 1.74ms · p99 5.17ms` | 16,222.0 req/s<br>`p50 3.84ms · p99 10.70ms` | 26,093.3 req/s<br>`p50 2.35ms · p99 8.88ms` | 634.1 MB |

- **Takeaway**: `Ferrox hybrid` beats `Puma 8.2 cluster` on **all 3 Rails endpoints** (**1.51×** on `/health`, **1.21×** with lower p99 on live SQLite `/api/products`, **1.54×** with lower p99 on `/api/products/featured`) and crushes `Kino 0.8` (**3.44×**, **7.59×**, **14.4×**). Single-process `Ferrox :ractor + CacheStore` delivers **4.91×** Kino's cached throughput at **148.9 MB RSS** (**4.26×** smaller than Puma).

---

## 2. [`rails-hello`](../rails-hello/README.md) — Edge Rails `8.2.0.alpha` + SQLite Hello-World Baseline

| Server | `GET /` | `GET /posts` (SQLite) | `GET /posts/cached` | Process Tree RSS |
|---|---:|---:|---:|---:|
| **`Ferrox hybrid (8p × 1w, fiber)` + `Ferrox::CacheStore`** | **45,123.8 req/s**<br>`p99 37.30ms` | **20,314.3 req/s**<br>`p99 32.80ms` | **40,725.8 req/s**<br>`p99 13.64ms` | **570.9 MB** |
| **`Ferrox :ractor (8w, direct)`** | 16,835.3 req/s<br>`p99 8.28ms` | 2,890.9 req/s<br>`p99 66.26ms` | 2,597.9 req/s<br>`p99 49.41ms` | 143.2 MB |
| **`Ferrox :ractor (8w)` + `Ferrox::CacheStore`** | 11,515.4 req/s<br>`p99 41.53ms` | 1,300.2 req/s<br>`p99 290.87ms` | 10,480.5 req/s<br>`p99 119.02ms` | **106.8 MB** |
| `Kino 0.8 :ractor (8x1)` | 4,866.9 req/s<br>`p99 71.66ms` | 1,163.9 req/s<br>`p99 746.39ms` | 2,302.7 req/s<br>`p99 43.41ms` | 161.8 MB |
| `Puma 8.2 cluster (8w × 5t)` | 24,416.5 req/s<br>`p99 15.30ms` | 12,133.9 req/s<br>`p99 30.76ms` | 12,845.0 req/s<br>`p99 29.34ms` | 927.9 MB |

- **Takeaway**: `Ferrox hybrid` beats `Puma 8.2 cluster` by **1.85×** (`GET /`), **1.67×** (`/posts`), and **3.17×** (`/posts/cached` with **2.15×** lower p99) while using **1.62× less RAM** (`570.9 MB` vs `927.9 MB`).

---

## 3. [`mixed-ssr-bff`](../mixed-ssr-bff/README.md) — Parallel Pure-Ruby SSR CPU + 20 ms Upstream Async I/O

| Server | `GET /api/fast` | `GET /ssr/article` (SSR) | `GET /bff/dashboard?io_ms=20` | Process Tree RSS |
|---|---:|---:|---:|---:|
| **`Ferrox :ractor (8w, fiber)`** | **136,574.9 req/s**<br>`p50 370µs · p99 2.40ms` | 43,654.5 req/s<br>`p50 1.07ms · p99 3.70ms` | **2,886.6 req/s**<br>`p50 21.26ms · p99 29.07ms` | **47.5 MB** |
| **`Ferrox hybrid (8p × 1w, fiber)`** | 101,183.6 req/s<br>`p50 402µs · p99 33.39ms` | **63,523.3 req/s**<br>`p50 713µs · p99 28.52ms` | 2,420.1 req/s<br>`p50 26.80ms · p99 30.24ms` | 147.4 MB |
| `Kino 0.8 :ractor (8x1)` | 119,386.0 req/s<br>`p50 412µs · p99 3.65ms` | 36,183.6 req/s<br>`p50 1.32ms · p99 9.17ms` | 364.3 req/s<br>`p50 172.96ms · p99 197.65ms` | 69.9 MB |
| `Kino 0.8 :ractor (8x8)` (64 OS threads) | 84,663.0 req/s<br>`p50 596µs · p99 4.47ms` | 5,354.1 req/s<br>`p50 8.63ms · p99 115.19ms` | 2,656.8 req/s<br>`p50 22.68ms · p99 41.45ms` | 137.3 MB |
| `Puma 8.2 single (1w × 16t)` | 31,410.0 req/s<br>`p50 1.81ms · p99 13.71ms` | 9,744.6 req/s<br>`p50 5.99ms · p99 19.47ms` | 584.0 req/s<br>`p50 107.47ms · p99 153.80ms` | 48.0 MB |
| `Puma 8.2 cluster (8w × 8t)` (64 OS threads) | 75,637.8 req/s<br>`p50 688µs · p99 140.11ms` | 49,024.3 req/s<br>`p50 1.23ms · p99 13.55ms` | 2,304.2 req/s<br>`p50 27.72ms · p99 41.03ms` | 298.1 MB |

- **Takeaway**: Ferrox sweeps **all 3 endpoints** — single-process `Ferrox :ractor (8w, fiber)` holds #1 on `/api/fast` (**136.6k req/s**, **1.14×** Kino, **1.81×** Puma) AND #1 on async `/bff/dashboard` (**2,886.6 req/s**, **7.92×** Kino 8x1, **1.09×** Kino 8x8 at **2.9× less RAM**, **1.25×** Puma cluster at **6.3× less RAM**), while `Ferrox hybrid` takes #1 on pure-Ruby SSR CPU at **63,523 req/s** (**1.30×** Puma cluster, **1.76×** Kino, **2× less RAM** than Puma).

---

## 4. [`realtime-hub`](../realtime-hub/README.md) — 256 KB Zero-Copy `sendfile(2)` + 32 Concurrent WebSockets + HTTP/2

| Server | `GET /assets/bundle.bin` (256 KB) | WebSocket `/ws` (`32 × 20 = 640` echo) | Process Tree RSS |
|---|---:|---:|---:|
| **`Ferrox hybrid (8p × 1w)`** | **18,451.3 req/s · 4.51 GB/s**<br>`p99 7.98ms` | **17,504.5 msg/s** (640/640 ok)<br>`rtt p50 0.552ms · p99 2.841ms` | 159.2 MB |
| **`Ferrox :ractor (8w)`** | **18,250.2 req/s · 4.46 GB/s**<br>`p99 27.26ms` | 11,880.2 msg/s (640/640 ok)<br>`rtt p50 0.692ms · p99 11.698ms` | **30.9 MB** |
| `Kino 0.8 :ractor (8x8)` | 6,261.0 req/s · 1.53 GB/s<br>`p99 24.42ms` | 14,014.2 msg/s (640/640 ok)<br>`rtt p50 0.872ms · p99 14.637ms` | 270.6 MB |
| `Puma 8.2 cluster (8w × 8t)` | 14,104.6 req/s · 3.45 GB/s<br>`p99 20.36ms` | 16,199.3 msg/s (640/640 ok)<br>`rtt p50 1.101ms · p99 5.399ms` | 1,137.4 MB |

- **Native `rustls` HTTPS + HTTP/2 (`h2`) verification**: `curl --http2` against Ferrox verified `HTTP/2 200` on `/health` and exact `262,144`-byte (`2:200:262144`) transfer on `/assets/bundle.bin`.
- **Takeaway**: `Ferrox hybrid` wins #1 on **both** 256 KB static transfer (**4.51 GB/s**, **2.95×** Kino, **1.31×** Puma, **2.55× lower p99** than Puma) and 32-socket WebSocket echo (**17,504.5 msg/s**, `p99 2.84 ms`, **7.1× less RAM than Puma's 1,137.4 MB**), while single-process `Ferrox :ractor` reaches **4.46 GB/s** on **30.9 MB RSS** (**36.8× less RAM** than Puma!).
