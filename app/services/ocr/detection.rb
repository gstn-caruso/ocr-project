module OCR
  class Detection
    def self.with_lock(wait: true)
      lock = ProjectFiles.lock("detection-#{Rails.env}")
      mode = wait ? File::LOCK_EX : File::LOCK_EX | File::LOCK_NB
      return unless lock.flock(mode)

      yield
    ensure
      lock&.close
    end

    def self.detect_page(project, number)
      image = ProjectFiles.new(project).page_image(number)
      @detector ||= Layout.new(Rails.configuration.x.ocr.model_path)
      @detector.detect(image)
    rescue ActiveRecord::RecordNotFound, Error
      raise
    rescue StandardError => error
      Rails.logger.warn("Detección de página #{number}: #{error.full_message}")
      raise Error, "Falló el detector en la página #{number}. Revisá el registro del editor."
    end
  end
end
