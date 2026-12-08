module Api
  class ExportsController < BaseController
    def create
      language = payload.fetch("language")
      unless OCR.languages.include?(language)
        raise OCR::Error, "El idioma de OCR no está instalado."
      end

      ignored = payload.fetch("ignored")
      unless ignored.is_a?(Array) && ignored.all? { |kind| OCR::KINDS.key?(kind) }
        raise OCR::Error, "Hay categorías desconocidas en la exportación."
      end

      confirmed_unreviewed = payload["confirmed_unreviewed"]
      if payload.key?("confirmed_unreviewed") && !(confirmed_unreviewed.is_a?(Integer) && confirmed_unreviewed >= 0)
        raise OCR::Error, "Confirmá la cantidad de páginas pendientes para exportar el PDF completo."
      end

      markdown = OCR::Markdown.new(project, language: language, ignored: ignored, force_ocr: payload["force_ocr"] == true)
      render json: markdown.export(confirmed_unreviewed: confirmed_unreviewed), status: :created
    end

    def show
      file = OCR::ProjectFiles.new(project).exports.join(params[:key]).glob("*.md").first
      raise ActiveRecord::RecordNotFound, "La exportación no existe." unless file

      send_file file, type: "text/markdown; charset=utf-8", disposition: "attachment"
    end
  end
end
