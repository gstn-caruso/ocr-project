class ExpireExportJob < ApplicationJob
  RETENTION = 30.minutes

  def self.schedule(task)
    set(wait_until: task.updated_at + RETENTION).perform_later(task.id)
  rescue RedisClient::Error => error
    Rails.logger.warn("No se pudo programar el descarte de la exportación #{task.id}: #{error.class}")
  end

  def perform(id)
    task = OcrTask.where(kind: "export", status: %w[completed failed]).find_by(id: id)
    task&.with_lock { task.discard_export! }
  rescue ActiveRecord::RecordNotFound
    # The export was downloaded or its project was deleted.
  end
end
