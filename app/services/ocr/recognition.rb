module OCR
  class Recognition
    ENGINES = %w[tesseract ollama ollama_remote].freeze

    def self.request_settings(payload, compare: false)
      language = payload.fetch("language")
      OCR.validate_language!(language)
      engine = payload.fetch("engine", "ollama")
      raise Error, I18n.t("jobs.errors.ocr_engine") unless ENGINES.include?(engine)
      raise Error, I18n.t("jobs.errors.ocr_model") if compare && engine == "tesseract"

      settings = { language: language, engine: engine }
      return settings if engine == "tesseract"

      remote = engine == "ollama_remote"
      model = payload.fetch("model", remote ? nil : Ollama::DEFAULT_MODEL)
      raise Error, I18n.t("jobs.errors.ocr_model") unless model.is_a?(String) && model.present?

      Ollama.new(model: model, remote: remote).check_model! if remote || payload.key?("model")
      settings.merge(model: model, verify_ocr: payload["verify_ocr"] == true)
    end

    def initialize(language:, engine: "ollama", model: Ollama::DEFAULT_MODEL)
      @language = language
      @engine = engine
      @model = model
      @ollama = Ollama.new(model: model, remote: engine == "ollama_remote") unless engine == "tesseract"
    end

    def recognize(crop, code: false, verify: false)
      return { "text" => tesseract(crop, code: code) } unless @ollama

      text, failure = primary_reading(crop, code: code)
      if failure
        result = { "text" => tesseract(crop, code: code), "fallback" => { "count" => 1, "reason" => failure } }
        result["verification"] = { "model" => @model, "error" => failure } if verify
        return result
      end

      result = { "text" => text }
      if verify
        yield if block_given?
        result["verification"] = verify_reading(crop, text, code: code)
      end
      result
    end

    def compare(crop, code: false)
      text = @ollama.transcribe(crop, code: code)
      compare_with_tesseract(crop, text, code: code)
    end

    private

    def primary_reading(crop, code:)
      return [nil, @unavailable] if @unavailable

      text = @ollama.transcribe(crop, code: code)
      return [text, nil] if text.present?

      [nil, I18n.t("jobs.errors.ocr_model_empty")]
    rescue Ollama::Unavailable => error
      @unavailable = error.message
      [nil, @unavailable]
    rescue OCR::Error => error
      [nil, error.message]
    end

    def tesseract(crop, code:)
      PDF.recognize_crop(crop, language: @language, dpi: PDF::OCR_DPI, code: code)
    end

    def verify_reading(crop, text, code:)
      compare_with_tesseract(crop, text, code: code)
    rescue OCR::Error => error
      { "model" => @model, "error" => error.message }
    end

    def compare_with_tesseract(crop, text, code:)
      other = tesseract(crop, code: code)
      left, right = [other, text].map { |value| normalize(value, code) }
      { "model" => @model, "engine" => @engine, "tesseract" => other, "ollama" => text,
        "agreement" => left.present? && left == right }
    end

    def normalize(text, code)
      value = text.unicode_normalize
      code ? value.gsub("\r\n", "\n").rstrip : value.gsub(/[[:space:]]+/, " ").strip
    end
  end
end
