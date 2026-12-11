# Rails SaaS Catalog

Edge Rails (8.2 main) production API benchmark comparing **`Ferrox::CacheStore`** (32-shard Rust `RwLock` memory shared across all Ractors), **`Ferrox :ractor`**, **`Kino :ractor`**, and multi-process **`Puma cluster`** (`:memory_store`).

## Endpoints

- `GET /health` — Rails status & cache configuration
- `GET /api/products` — ActiveRecord SQLite query returning top 20 active plans
- `GET /api/products/featured` — `Rails.cache.fetch("catalog:featured:v1")` aggregating featured plans and category counts
- `POST /api/products` — Creates a catalog plan and invalidates `catalog:featured:v1`

## Run Locally

```sh
bundle install
CACHE_MODE=ferrox bundle exec ruby --yjit run_ferrox.rb ractor 9292 8 direct
# or run the full shootout:
bundle exec ruby --yjit bench.rb
```
