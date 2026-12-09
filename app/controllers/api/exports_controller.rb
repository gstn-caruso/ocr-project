module Api
  class ExportsController < BaseController
    def create
      language = payload.fetch("language")
      OCR.validate_language!(language)

      ignored = payload.fetch("ignored")
      unless ignored.is_a?(Array) && ignored.all? { |kind| OCR::KINDS.key?(kind) }
        raise OCR::Error, "Hay categorías desconocidas en la exportación."
      end

      confirmed_unreviewed = payload["confirmed_unreviewed"]
      if payload.key?("confirmed_unreviewed") && !(confirmed_unreviewed.is_a?(Integer) && confirmed_unreviewed >= 0)
        raise OCR::Error, "Confirmá la cantidad de páginas pendientes para exportar."
      end

      task = project.with_lock do
        if project.ocr_tasks.pending.exists?(kind: "export")
          raise OCR::Conflict, "Ya hay una exportación en curso para este proyecto."
        end

        pages = selected_pages
        if pages || !confirmed_unreviewed.nil?
          pages ||= (1..project.total).to_a
          project.check_unreviewed_count!(confirmed_unreviewed || 0, page_numbers: pages)
        else
          pages = project.pages.where(approved: true).order(:number).pluck(:number)
        end
        raise OCR::Error, "Aprobá al menos una página antes de exportar." if pages.empty?

        key = "#{Time.current.utc.strftime('%Y%m%d-%H%M%S')}-#{SecureRandom.hex(3)}"
        project.ocr_tasks.create!(kind: "export", total: pages.length, settings: {
          language: language, ignored: ignored, force_ocr: payload["force_ocr"] == true,
          verify_ocr: payload["verify_ocr"] == true,
          confirmed_unreviewed: confirmed_unreviewed || 0, page_numbers: pages, key: key
        })
      end
      task.enqueue
      render json: task.summary, status: :accepted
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
