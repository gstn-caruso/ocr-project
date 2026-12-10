class RunOcrTaskJob < ApplicationJob
  def perform(id)
    lock = OCR::ProjectFiles.lock("ocr-task-#{id}")
    return unless lock.flock(File::LOCK_EX | File::LOCK_NB)

    task = OcrTask.pending.find_by(id: id)
    return unless task

    if task.kind == "apply_examples" || (task.kind == "export" && task.settings.key?("key"))
      task.update!(status: "cancelled")
      return
    end

    task.update!(status: "running")
    result = case task.kind
    when "import" then import(task)
    when "recognize" then recognize(task)
    when "compare" then compare(task)
    when "export" then export(task)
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
    ExpireExportJob.schedule(task) if task&.kind == "export" && %w[completed failed].include?(task.status)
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
    settings = task.settings
    task.update!(phase: "recognizing")
    task.project.page_at(task.page_number).recognize_text(settings.fetch("zone"), settings.fetch("language"),
      engine: settings.fetch("engine", "ollama"), model: settings.fetch("model", OCR::Ollama::DEFAULT_MODEL),
      verify: settings["verify_ocr"]) do
      task.update!(phase: "verifying")
    end
  end

  def compare(task)
    settings = task.settings
    zone, language, model = settings.values_at("zone", "language", "model")
    task.project.page_at(task.page_number).compare_recognition(zone, language,
      engine: settings.fetch("engine", "ollama"), model: model)
  end

  def export(task)
    settings = task.settings
    markdown = OCR::Markdown.new(task.project, language: settings.fetch("language"),
      engine: settings.fetch("engine", "ollama"), model: settings.fetch("model", OCR::Ollama::DEFAULT_MODEL),
      ignored: settings.fetch("ignored"), verify_ocr: settings["verify_ocr"])
    markdown.export(destination: task.export_file, confirmed_unreviewed: settings.fetch("confirmed_unreviewed"),
      page_numbers: settings.fetch("page_numbers"),
      prepared: %w[rendering verifying packaging].include?(task.phase)) do |phase, processed|
      task.update!(phase: phase, processed: processed)
    end
  end
end
