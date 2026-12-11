class ExpireExportJob < ApplicationJob
  RETENTION = 30.minutes

  def self.schedule(task)
    OCR::JobQueue.enqueue_once(self, task.id, wait_until: task.updated_at + RETENTION) do
      OcrTask.expirable_exports.exists?(task.id)
    end
  rescue SolidQueue::Job::EnqueueError => error
    Rails.logger.warn("No se pudo programar el descarte de la exportación #{task.id}: #{error.class}")
  end

  def perform(id)
    task = OcrTask.expirable_exports.find_by(id: id)
    task&.with_lock { task.discard_export! }
  rescue ActiveRecord::RecordNotFound
    # The export was downloaded or its project was deleted.
  end
end
