# frozen_string_literal: true

ENV["RAILS_ENV"] ||= "production"
require "bundler/setup"
require "rails"
require "active_record/railtie"
require "action_controller/railtie"
require "fileutils"
require "json"

FileUtils.mkdir_p(File.expand_path("storage", __dir__))
ENV["DATABASE_URL"] = "sqlite3:#{File.expand_path("storage/catalog.sqlite3", __dir__)}?max_connections=64"

RACTOR_MODE = ENV["RAILS_RACTOR"] != "0"
CACHE_MODE = ENV.fetch("CACHE_MODE", "null")
ActiveSupport::Ractors.unshareable_proc_action = :raise if RACTOR_MODE

class Product < ActiveRecord::Base
  validates :sku, presence: true
  validates :name, presence: true
  validates :price_cents, numericality: { greater_than_or_equal_to: 0 }
end

class HealthController < ActionController::Base
  def show
    render body: { status: "ok", rails: Rails.version, cache: CACHE_MODE, ractor: RACTOR_MODE }.to_json,
           content_type: "application/json"
  end
end

class ProductsController < ActionController::Base
  skip_forgery_protection

  FEATURED_CACHE_KEY = "catalog:featured:v1"

  def index
    rows = Product.order(id: :asc).limit(20).to_a
    render_json({
      count: Product.count,
      cache: CACHE_MODE,
      products: rows.map { |p| { id: p.id, sku: p.sku, name: p.name, category: p.category, price_cents: p.price_cents } }
    })
  end

  def featured
    payload = Rails.cache.fetch(FEATURED_CACHE_KEY, expires_in: 60) do
      rows = Product.order(price_cents: :desc).limit(50).to_a.select(&:active)
      categories = Hash.new(0)
      rows.each { |p| categories[p.category] += 1 }
      {
        cached_via: CACHE_MODE,
        total_active: rows.size,
        categories: categories,
        featured: rows.first(12).map do |p|
          {
            id: p.id,
            sku: p.sku,
            name: p.name,
            category: p.category,
            price_cents: p.price_cents,
            features: JSON.parse(p.features_json)
          }
        end
      }
    end
    render_json(payload)
  end

  def create
    product = Product.new(
      sku: params.require(:sku),
      name: params.require(:name),
      category: params.fetch(:category, "core"),
      price_cents: Integer(params.fetch(:price_cents, 4900)),
      features_json: Array(params[:features]).to_json,
      active: true
    )
    if product.save
      Rails.cache.delete(FEATURED_CACHE_KEY)
      render_json(product.as_json(only: %i[id sku name category price_cents]), status: :created)
    else
      render_json({ errors: product.errors.full_messages }, status: :unprocessable_content)
    end
  end

  private

  def render_json(payload, status: :ok)
    render body: payload.to_json, content_type: "application/json", status: status
  end
end

class CatalogApp < Rails::Application
  config.load_defaults Rails::VERSION::STRING.to_f.floor(1)
  config.eager_load = true
  config.enable_reloading = false
  config.consider_all_requests_local = false
  config.secret_key_base = "ferrox-rails-saas-catalog-not-a-secret"
  config.hosts.clear

  quiet = ENV["RAILS_QUIET"] == "1"
  if RACTOR_MODE
    log_io = quiet ? File.open(File::NULL, "w") : $stdout
    config.logger = ActiveSupport::TaggedLogging.ractor_logger(log_io)
  else
    config.logger = ActiveSupport::Logger.new(quiet ? File::NULL : $stdout)
  end

  config.public_file_server.enabled = false
  case CACHE_MODE
  when "ferrox"
    require "ferrox"
    config.cache_store = Ferrox::CacheStore.new(max_entries: 10_000)
  when "memory"
    config.cache_store = :memory_store, { size: 32.megabytes }
  else
    config.cache_store = :null_store
  end
  config.i18n.fallbacks = true

  routes.append do
    get "health", to: "health#show"
    get "api/products", to: "products#index"
    get "api/products/featured", to: "products#featured"
    post "api/products", to: "products#create"
  end
end

CatalogApp.initialize!

ActiveRecord::Base.connection_pool.with_connection do |conn|
  conn.execute("PRAGMA journal_mode = WAL")
  conn.execute("PRAGMA synchronous = NORMAL")
  conn.create_table(:products, if_not_exists: true) do |t|
    t.string :sku, null: false
    t.string :name, null: false
    t.string :category, null: false
    t.integer :price_cents, null: false, default: 0
    t.text :features_json, null: false, default: "[]"
    t.boolean :active, null: false, default: true
    t.timestamps
  end
end

if Product.none?
  categories = %w[compute storage observability security ai-gateway].freeze
  records = (1..50).map do |i|
    {
      sku: format("FX-PLAN-%03d", i),
      name: "Ferrox Cloud Plan #{i}",
      category: categories[i % categories.size],
      price_cents: 1900 + (i * 250),
      features_json: ["#{i * 2} vCPU", "#{i * 4} GB NVMe", "HTTP/2 + Ractor", "99.99% SLA"].to_json,
      active: true
    }
  end
  Product.insert_all!(records)
end

Product.define_attribute_methods
Rails.backtrace_cleaner.remove_filters!
