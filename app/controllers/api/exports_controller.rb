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
        raise OCR::Error, "Confirmá la cantidad de páginas pendientes para exportar."
      end

      markdown = OCR::Markdown.new(project, language: language, ignored: ignored, force_ocr: payload["force_ocr"] == true)
      render json: markdown.export(confirmed_unreviewed: confirmed_unreviewed, page_numbers: selected_pages), status: :created
    end

    def show
      file = OCR::ProjectFiles.new(project).exports.join(params[:key]).glob("*.md").first
      raise ActiveRecord::RecordNotFound, "La exportación no existe." unless file

      send_file file, type: "text/markdown; charset=utf-8", disposition: "attachment"
    end

    private

    def selected_pages
      return unless payload.key?("page_numbers")

      numbers = payload["page_numbers"]
      total = project.total
      unless numbers.is_a?(Array) && numbers.any? && numbers.all? { |number| number.is_a?(Integer) && number.between?(1, total) }
        raise OCR::Error, "Elegí al menos una página válida del PDF (1 a #{total})."
      end

      numbers.uniq.sort
    end
  end
end
