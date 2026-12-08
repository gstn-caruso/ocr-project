module Api
  class StatusController < BaseController
    def health
      render json: { app: "ocr-editor" }
    end

    def options
      render json: { kinds: OCR::KINDS, languages: OCR.languages, ignored: OCR::Markdown::DEFAULT_IGNORED }
    end
  end
end
