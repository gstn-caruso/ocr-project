module Api
  class ExportsController < BaseController
    def create
      settings = OCR::Recognition.request_settings(payload)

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

        project.ocr_tasks.create!(kind: "export", total: pages.length, settings: settings.merge(
          ignored: ignored,
          confirmed_unreviewed: confirmed_unreviewed || 0, page_numbers: pages
        ))
      end
      task.enqueue
      summary = task.summary
      task.destroy! if task.status == "failed"
      render json: summary, status: :accepted
    end

    def show
      return head :method_not_allowed if request.head?

      file = nil
      task = project.ocr_tasks.find_by!(id: params[:export_id], kind: "export", status: "completed")
      task.with_lock do
        file = task.export_file.open("rb")
        task.discard_export!
      end
      response.content_type = "application/zip"
      response.headers["Content-Disposition"] = ActionDispatch::Http::ContentDisposition.format(
        disposition: "attachment", filename: task.result.fetch("filename")
      )
      response.headers["Content-Length"] = file.size.to_s
      chunks = Enumerator.new do |stream|
        while (chunk = file.read(64.kilobytes))
          stream << chunk
        end
      end
      self.response_body = Rack::BodyProxy.new(chunks) { file.close }
    rescue Errno::ENOENT
      raise ActiveRecord::RecordNotFound, "La descarga ya no está disponible."
    ensure
      file&.close unless performed?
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
