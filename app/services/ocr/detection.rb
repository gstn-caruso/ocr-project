module OCR
  class Detection
    def self.with_lock
      lock = ProjectFiles.lock("detection-#{Rails.env}")
      lock.flock(File::LOCK_EX)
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
