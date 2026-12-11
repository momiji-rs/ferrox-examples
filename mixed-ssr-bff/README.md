# Mixed SSR + Async BFF

Demonstrates parallel pure-Ruby HTML server-side rendering combined with non-blocking Fiber-scheduled upstream I/O (`20 ms` simulated microservice calls) across **Ferrox**, **Kino**, and **Puma**.

## Endpoints

- `GET /api/fast` — Minimal JSON health/ping endpoint
- `GET /ssr/article` — Pure-Ruby Markdown-to-HTML SSR article renderer (`~4 KB` HTML)
- `GET /bff/dashboard?io_ms=20` — Simulates `20 ms` upstream API wait + JSON aggregation
- `GET /health` — Runtime metadata

## Run Locally

```sh
ruby --yjit run_ferrox.rb ractor 9292 8 fiber
# or run the full 5-server shootout:
ruby --yjit bench.rb
```
