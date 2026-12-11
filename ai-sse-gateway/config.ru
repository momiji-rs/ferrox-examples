# frozen_string_literal: true

require_relative "app"

if ENV["USE_RACK_CORS"] == "1"
  require "rack/cors"
  use Rack::Cors do
    allow do
      origins(*AiSseGateway::ALLOWED_ORIGINS)
      resource "/v1/*", headers: :any, methods: %i[get post options], max_age: 600
    end
  end
end

run AiSseGateway::App.build
