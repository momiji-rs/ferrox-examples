# Realtime Hub

Single-process WebSocket (`rack.hijack`), zero-copy 256 KB static file `sendfile(2)` (`#to_path`), and native `rustls` TLS + HTTP/2 (`h2`) showcase comparing **Ferrox**, **Kino**, and **Puma**.

## Endpoints

- `GET /` — Interactive browser WebSocket demo
- `GET /health` — Protocol (`HTTP/1.1` vs `HTTP/2`) and runtime JSON
- `GET /assets/bundle.bin` — 256 KB binary asset served via `#to_path` (Ferrox uses zero-copy `sendfile(2)` over plain TCP)
- `GET /ws` — RFC 6455 WebSocket echo endpoint via standard `env["rack.hijack"]`

## Run Locally

```sh
ruby --yjit run_ferrox.rb ractor 9292 8 direct
# or run static + WebSocket + HTTP/2 shootout:
ruby --yjit bench.rb
```
