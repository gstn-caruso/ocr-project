class OcrTask < ApplicationRecord
  belongs_to :project, optional: true
  has_one_attached :source_upload

  scope :pending, -> { where(status: %w[queued running]) }
  scope :active, -> { where(status: %w[queued running paused]) }

  def running?
    status == "running"
  end

  def enqueue
    RunOcrTaskJob.perform_later(id)
  rescue RedisClient::Error => failure
    Rails.logger.warn("No se pudo encolar el trabajo OCR #{id}: #{failure.class}")
    self.class.where(id: id, status: "queued").update_all(status: "failed",
      error: I18n.t("jobs.errors.unavailable"), updated_at: Time.current)
    reload
  end

  def summary(include_result: false)
    visible_result = if kind == "export" && !include_result
      result&.slice("key", "filename", "pages", "fallback")&.tap do |export|
        export["verification"] = result["verification"].except("samples") if result["verification"]
      end
    else
      result
    end
    {
      id: id, kind: kind, status: status, phase: phase, zone_id: zone_id,
      processed: processed, total: total, result: visible_result, error: error,
      created_at: created_at.iso8601
    }
  end
end
