# frozen_string_literal: true

bind "tcp://#{ENV.fetch("HOST", "127.0.0.1")}:#{ENV.fetch("PORT", "9292")}"
worker_count = ENV.fetch("WORKERS", "8").to_i
workers worker_count if worker_count > 0
t = ENV.fetch("THREADS", "8").to_i
threads t, t
preload_app! if worker_count > 0
quiet true
