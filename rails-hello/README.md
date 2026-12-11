# Rails Hello World

Minimal Edge Rails (`8.2.0.alpha`) + SQLite Ractor-native benchmark migrated from the main `ferrox` repository, modeled after Kino's `rails-hello` benchmark.

## Endpoints

- `GET /` — Plain-text Rails hello response
- `GET /posts` — SQLite ActiveRecord query + JSON serialization
- `GET /posts/cached` — Cached query benchmark (`Ferrox::CacheStore` when `FERROX_CACHE=1`)
- `POST /posts` — Creates a post record in SQLite

## Run Locally

```sh
bundle install
bundle exec ruby --yjit run_ferrox.rb ractor 9299 8 fiber
# or compare Ferrox vs Kino vs Puma:
bundle exec ruby --yjit bench.rb
```
