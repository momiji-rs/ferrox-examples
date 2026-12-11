# Hetzner Cloud `ccx33` (`ash` / Ashburn, VA) Benchmark Results

Reproducible shootout executed on **2026-12-11** on a fresh Hetzner Cloud **`ccx33`** dedicated x86_64 instance using [`ai-sse-gateway`](../ai-sse-gateway/README.md) and [`benchmarks/run_shootout.rb`](run_shootout.rb).

## Environment & Hardware

| Component | Specification |
|---|---|
| **VPS Type & Location** | Hetzner Cloud `ccx33` — `ash` (Ashburn, VA, us-east) |
| **CPU** | 8 dedicated vCPUs (`AMD EPYC-Milan Processor`, 4 cores × 2 threads) |
| **Memory** | 30 GiB RAM (0 B swap) |
| **Container Runtime** | Docker 29.1.3 on Ubuntu 24.04 (`--network host --ulimit nofile=65536:65536`) |
| **Ruby** | `ruby:4.0-slim` — Ruby `4.0.10` with `--yjit` (`RUBYOPT="--yjit"`) |
| **Servers Tested** | `ferrox 0.2.0` (`x86_64-linux` native gem) vs `puma 6.5.0` + `rack-cors 2.0.2` (`rack 3.1.18`) |
| **Load Generators** | `oha 1.17.0` (`-z 10s -c 64`) & [`benchmarks/sse_bench.rb`](sse_bench.rb) (`-c 300`) |

---

## Zero-Compiler Precompiled Native Gem Verification

Verified inside clean upstream Docker images with **no `gcc` and no `rustc`/`cargo` installed**:

| Container Image | Native Gem Artifact | `gem install` Time | Live Ractor HTTP Smoke Test |
|---|---|---|---|
| `ruby:4.0-slim` (Debian glibc) | `ferrox-0.2.0-x86_64-linux.gem` | **454 ms** | `200 ok:0.2.0` (`Ferrox::VERSION == 0.2.0`) |
| `ruby:4.0-alpine` (musl) | `ferrox-0.2.0-x86_64-linux-musl.gem` | **554 ms** | `200 ok:0.2.0` (`Ferrox::VERSION == 0.2.0`) |

*(Note: By contrast, installing `puma 6.5.0` / `nio4r` in the benchmark image required `build-essential` to compile C extensions.)*

---

## Shootout Results

### 1. Memory Footprint (`Linux /proc/<pid>/smaps_rollup` Tree PSS) & Cold Startup

| Server | Boot PSS | Loaded Steady PSS | Cold Start (`spawn -> 200 /health`, median of 5) |
|---|---:|---:|---:|
| **`Ferrox :ractor (8w)`** | **16.68 MB** | **44.37 MB** | **198.82 ms** |
| `Puma single (1w × 16t)` | 20.81 MB | 93.40 MB | — |
| `Puma cluster (8w × 16t)` | 51.78 MB | **700.29 MB** (15.8×) | 339.68 ms |

---

### 2. Parallel Ruby CPU, Shared Cache & 500-Origin CORS (`oha -z 10s -c 64`, 100% 2xx)

| Workload | `Ferrox :ractor (8w)` | `Puma single (1w × 16t)` | `Puma cluster (8w × 16t)` | Ferrox vs Puma single | Ferrox vs Puma cluster |
|---|---|---|---|---|---|
| **Parallel Ruby CPU** (`GET /v1/compute?work=150`) | **9,431.9 req/s**<br>`p50=6.58ms · p99=10.26ms` | 1,370.7 req/s<br>`p50=10.09ms · p99=18.15ms` | 10,701.0 req/s<br>`p50=6.43ms · p99=17.58ms` | **6.9× req/s**<br>**1.77× lower p99** | 88% req/s at **1/15.8× RAM**<br>**1.71× lower p99** |
| **Shared Cache JSON** (`GET /v1/cache/hot`, 2 KB) | **119,528.2 req/s**<br>`p50=0.39ms · p99=1.96ms` | 4,736.1 req/s<br>`p50=3.02ms · p99=169.20ms` | 46,707.7 req/s<br>`p50=1.27ms · p99=3.58ms` | **25.2× req/s**<br>**86× lower p99** | **2.56× req/s**<br>**1.83× lower p99** |
| **500-Origin CORS Preflight** (`OPTIONS /v1/chat/stream`) | **186,191.4 req/s**<br>`p50=0.35ms · p99=0.48ms` | 2,869.6 req/s<br>`p50=5.43ms · p99=262.73ms` | 31,645.9 req/s<br>`p50=1.94ms · p99=4.63ms` | **64.9× req/s**<br>**547× lower p99** | **5.88× req/s**<br>**9.65× lower p99** |

---

### 3. 300 Concurrent SSE Streams (`GET /v1/chat/stream?tokens=20&delay_ms=25`, ~475 ms nominal stream)

| Server | Completed | Total Wall Time | TTFB `p50` / `p99` | Stream Completion `p50` / `p99` |
|---|---:|---:|---:|---:|
| **`Ferrox :ractor (8w)`** (`Ferrox::Scheduler` Fibers) | **300 / 300** | **618.16 ms** | **61.53 ms / 85.01 ms** | **545.44 ms / 567.86 ms** |
| `Puma single (1w × 16t)` | 300 / 300 | 9,197.81 ms | 4,546.96 ms / 8,829.27 ms | 4,825.27 ms / 9,100.74 ms |
| `Puma cluster (8w × 16t)` (128 threads total) | 300 / 300 | 1,972.52 ms | 681.38 ms / 1,619.53 ms | 951.04 ms / 1,889.91 ms |

- Ferrox holds all 300 SSE streams concurrently inside non-blocking Fibers scheduled by Rust `mio`, finishing **14.9× faster wall time than Puma single** and **3.2× faster wall time (3.3× lower p99) than an 8-worker / 128-thread Puma cluster** while using **44.37 MB** vs **700.29 MB** PSS.

---

### 4. Native `rustls` HTTPS + HTTP/2 (`h2` ALPN, Single Process — Zero Sidecar Proxy)

| Benchmark | Throughput | `p50` / `p99` Latency | Steady PSS | Statuses |
|---|---:|---:|---:|---:|
| `oha --http2 -z 10s -c 64 https://127.0.0.1/v1/cache/hot` | **51,166.6 req/s** | **1.25 ms / 2.03 ms** | **32.95 MB** | 511,913 × `200` (0 errors) |
