# AI SSE Gateway

Flagship showcase application for **Ferrox**, demonstrating how a single Ruby 4.0 Ractor-native process outperforms both single-process threaded servers and multi-process cluster deployments across CPU parallelism, shared memory caching, pre-Rack Rust CORS, concurrent SSE streaming, and native HTTP/2 (`h2` with `rustls`).

## Endpoints

| Method & Path | Description | Highlights Tested |
|---|---|---|
| `GET /` | Interactive browser dashboard | Live SSE, CPU, cache & protocol status |
| `GET /health` | Server metadata & protocol JSON | Confirms `:ractor` mode, YJIT & `HTTP/2` |
| `GET /v1/chat/stream` | Simulated LLM token SSE stream (`tokens`, `delay_ms`) | Non-blocking `Ferrox::Scheduler` Fibers (`sleep` yields cleanly across all cores) |
| `GET /v1/compute` | Pure-Ruby SHA-256 + scoring loop (`work=150`) | True multi-core Ractor GVL bypass |
| `GET /v1/cache/hot` | Cached 2 KB model catalog JSON | 32-shard Rust `RwLock` (`Ferrox::CacheStore`) shared across all Ractors with zero copies |
| `OPTIONS /v1/*` | 500-origin CORS preflight (`tenant-1..500.example.com`) | Handled in Rust before Ruby is ever invoked |

## Quick Start

```sh
# HTTP/1.1 + h2c
CACHE_BACKEND=ferrox RUBYOPT="--yjit" ferrox -C ai-sse-gateway/ferrox.rb ai-sse-gateway/config.ru

# Native rustls HTTPS + HTTP/2 (ALPN h2)
TLS_CERT=/path/to/cert.pem TLS_KEY=/path/to/key.pem \
  CACHE_BACKEND=ferrox RUBYOPT="--yjit" ferrox -C ai-sse-gateway/ferrox.rb ai-sse-gateway/config.ru
```
