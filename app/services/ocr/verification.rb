module OCR
  class Verification
    def initialize(model: Ollama::DEFAULT_MODEL)
      @model = model
      @ollama = Ollama.new(model: model)
    end

    def compare(crop, text, code: false)
      reading = @ollama.transcribe(crop, code: code)
      left, right = [text, reading].map { |value| normalize(value, code) }
      { "model" => @model, "tesseract" => text, "ollama" => reading,
        "agreement" => left.present? && left == right }
    end

    def check(crop, text, code: false)
      raise @unavailable if @unavailable

      compare(crop, text, code: code)
    rescue Ollama::Unavailable => error
      @unavailable = error
      { "model" => @model, "error" => error.message }
    rescue OCR::Error => error
      { "model" => @model, "error" => error.message }
    end

    private

    def normalize(text, code)
      value = text.unicode_normalize
      code ? value.gsub("\r\n", "\n").rstrip : value.gsub(/[[:space:]]+/, " ").strip
    end
  end
end
