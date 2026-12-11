class OcrTask < ApplicationRecord
  belongs_to :project, optional: true
  has_one_attached :source_upload

  scope :pending, -> { where(status: %w[queued running]) }
  scope :active, -> { where(status: %w[queued running paused]) }
  scope :pending_worker_tasks, -> { pending.where(kind: %w[import recognize compare export]) }
  scope :completed_zip_exports, -> {
    where(kind: "export", status: "completed").where("json_extract(result, '$.filename') LIKE '%.zip'")
  }
  scope :expirable_exports, -> { completed_zip_exports.or(where(kind: "export", status: "failed")) }

  def running?
    status == "running"
  end

  def enqueue
    RunOcrTaskJob.enqueue_task(id)
  rescue SolidQueue::Job::EnqueueError => failure
    Rails.logger.warn("No se pudo encolar el trabajo OCR #{id}: #{failure.class}")
    self.class.where(id: id, status: "queued").update_all(status: "failed",
      error: I18n.t("jobs.errors.unavailable"), updated_at: Time.current)
    reload
  end

  def export_file
    OCR::ProjectFiles.new(project).path.join(".exports", id.to_s, "export.zip")
  end

  def discard_export!
    FileUtils.rm_rf(export_file.dirname)
    destroy!
  end

  def summary
    {
      id: id, kind: kind, status: status, phase: phase, zone_id: zone_id,
      processed: processed, total: total, result: result, error: error,
      created_at: created_at.iso8601
    }
  end
end
