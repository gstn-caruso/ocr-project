require "sidekiq/web"

Sidekiq::Web.configure { |web| web.app_url = "/admin" }

redis_options = if ENV["REDIS_URL"].present?
  { url: ENV.fetch("REDIS_URL") }
else
  { path: ENV.fetch("OCR_REDIS_SOCKET", Rails.configuration.x.ocr.data_directory.join("queue.sock").to_s) }
end

Sidekiq.configure_client { |config| config.redis = redis_options }
Sidekiq.configure_server do |config|
  config.redis = redis_options
  config.on(:startup) do
    Rails.application.executor.wrap do
      Project.where(mode: %w[running paused]).find_each(&:track_pending_detection)
      DetectPagesJob.perform_later if Project.running.exists?
      OcrTask.pending.where.not(kind: "detect").find_each { |task| RunOcrTaskJob.perform_later(task.id) }
      OcrTask.where(kind: "export", status: %w[completed failed]).find_each do |task|
        ExpireExportJob.schedule(task) unless task.settings.key?("key")
      end
    end
  end
end
