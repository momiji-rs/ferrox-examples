# frozen_string_literal: true

host ENV.fetch("HOST", "127.0.0.1")
port Integer(ENV.fetch("PORT", "9292"))
workers Integer(ENV.fetch("WORKERS", "8"))
mode ENV.fetch("MODE", "ractor").to_sym
fiber_scheduler ENV.fetch("FIBER_SCHEDULER", "true") != "false"
