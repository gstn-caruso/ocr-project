class RunOcrTaskJob < ApplicationJob
  def perform(id)
    lock = OCR::ProjectFiles.lock("ocr-task-#{id}")
    return unless lock.flock(File::LOCK_EX | File::LOCK_NB)

    task = OcrTask.pending.find_by(id: id)
    return unless task

    task.update!(status: "running")
    result = case task.kind
    when "import" then import(task)
    when "recognize" then recognize(task)
    when "compare" then compare(task)
    when "export" then export(task)
    when "apply_examples" then { changed: task.project.apply_examples }
    else raise OCR::Error, I18n.t("jobs.errors.unknown_kind")
    end
    task.update!(status: "completed", processed: task.total, result: result)
  rescue ActiveRecord::RecordNotFound
    OcrTask.pending.where(id: id).update_all(status: "failed", error: I18n.t("jobs.errors.missing_input"))
  rescue OCR::Error => error
    task&.update!(status: "failed", error: error.message)
  rescue StandardError => error
    Rails.logger.error("Trabajo OCR #{id}: #{error.full_message}")
    task&.update!(status: "failed", error: I18n.t("jobs.errors.interrupted"))
  ensure
    lock&.close
    task.source_upload.purge if task&.kind == "import" && %w[completed failed].include?(task.status)
  end

  private

  def import(task)
    project = task.source_upload.open do |file|
      OCR::ProjectImport.from_pdf(file, task.settings.fetch("filename"))
    end
    task.project = project
    { project_id: project.fingerprint }
  end

  def recognize(task)
    zone = task.settings.fetch("zone")
    task.update!(phase: "recognizing")
    task.project.page_at(task.page_number).recognize_text(zone, task.settings.fetch("language"),
      verify: task.settings["verify_ocr"]) do
      task.update!(phase: "verifying")
    end
  end

  def compare(task)
    zone, language, model = task.settings.values_at("zone", "language", "model")
    task.project.page_at(task.page_number).compare_recognition(zone, language, model: model)
  end

  def export(task)
    settings = task.settings
    markdown = OCR::Markdown.new(task.project, language: settings.fetch("language"),
      ignored: settings.fetch("ignored"), force_ocr: settings.fetch("force_ocr"), verify_ocr: settings["verify_ocr"])
    result = markdown.export(confirmed_unreviewed: settings.fetch("confirmed_unreviewed"),
      page_numbers: settings.fetch("page_numbers"), key: settings.fetch("key"),
      prepared: %w[rendering verifying].include?(task.phase)) do |phase, processed|
      task.update!(phase: phase, processed: processed)
    end
    result.merge("markdown" => result.fetch("markdown").slice(0, 12000))
  end
end
