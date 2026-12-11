# frozen_string_literal: true

bind "tcp://#{ENV.fetch("HOST", "0.0.0.0")}:#{ENV.fetch("PORT", "8080")}"

worker_count = ENV.fetch("WORKERS", "8").to_i
workers worker_count if worker_count > 0

min_t = ENV.fetch("MIN_THREADS", "4").to_i
max_t = ENV.fetch("MAX_THREADS", "16").to_i
threads min_t, max_t

preload_app! if worker_count > 0
quiet true
