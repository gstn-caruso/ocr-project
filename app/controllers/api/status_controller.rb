module Api
  class StatusController < BaseController
    def health
      render json: { app: "ocr-editor", version: MesaOcr::VERSION }
    end

    def options
      render json: { kinds: OCR::KINDS, languages: OCR.languages, ignored: OCR::Markdown::DEFAULT_IGNORED,
        ocr_kinds: OCR::RECOGNIZABLE_KINDS, ollama_models: OCR::Ollama.models }
    end
  end
end
