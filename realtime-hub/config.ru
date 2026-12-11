# frozen_string_literal: true

require_relative "app"
run RealtimeHub::App.new(asset_path: RealtimeHub.ensure_asset!)
