require_relative "boot"

require "rails"
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
require "action_view/railtie"
require "rails/test_unit/railtie"

Bundler.require(*Rails.groups)

module MesaOcr
  VERSION = File.read(File.expand_path("../VERSION", __dir__)).strip.freeze

  class Application < Rails::Application
    config.load_defaults 8.1
    config.i18n.available_locales = [:"es-AR", :en]
    config.i18n.default_locale = :"es-AR"
    config.i18n.fallbacks = [:en]
    config.autoload_lib(ignore: %w[assets tasks])
    Rails.autoloaders.each { |loader| loader.inflector.inflect("ocr" => "OCR", "pdf" => "PDF") }

    config.x.ocr.data_directory = Pathname.new(File.expand_path(
      ENV.fetch("OCR_DATA_DIR", Rails.env.test? ? "tmp/ocr-test" : "projects"), root
    ))
    config.x.ocr.model_path = File.expand_path(ENV.fetch("OCR_MODEL", "models/layout.onnx"), root)
    config.hosts = ["localhost", "127.0.0.1", "[::1]"]
    config.active_storage.service = :local
    config.active_storage.draw_routes = false
    config.active_storage.variant_processor = :disabled
    config.active_storage.touch_attachment_records = false
    config.active_job.queue_adapter = :solid_queue
    config.solid_queue.connects_to = { database: { writing: :queue } }
    config.solid_queue.use_skip_locked = false
    config.solid_queue.process_heartbeat_interval = 5.seconds
    config.solid_queue.process_alive_threshold = 30.seconds
    config.solid_queue.shutdown_timeout = 25.seconds
    config.generators.system_tests = nil
  end
end
