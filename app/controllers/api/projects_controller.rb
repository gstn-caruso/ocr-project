module Api
  class ProjectsController < BaseController
    def index
      render json: { projects: Project.order(updated_at: :desc).map(&:summary) }
    end

    def show
      examples_task = project.ocr_tasks.where(kind: "apply_examples").last
      render json: project.summary.merge(index: project.page_index, exports: project.export_tasks.map(&:summary),
        examples_task: examples_task&.summary)
    end

    def create
      upload = params[:pdf]
      task = if upload.is_a?(ActionDispatch::Http::UploadedFile)
        queue_import(upload.tempfile, upload.original_filename)
      elsif request.media_type == "application/pdf"
        import_pdf_body
      else
        raise OCR::Error, "Elegí un archivo PDF válido."
      end
      task.enqueue
      task.source_upload.purge if task.status == "failed"
      render json: task.summary, status: :accepted
    end

    def import_status
      render json: OcrTask.where(kind: "import").find(params[:id]).summary
    end

    def destroy_many
      ids = payload["ids"]
      unless ids.is_a?(Array) && ids.any? && ids.all? { |id| id.is_a?(String) && id.match?(/\A[a-f0-9]{64}\z/) }
        raise OCR::Error, "Elegí los proyectos que querés eliminar."
      end

      render json: { deleted: OCR::ProjectFiles.delete_projects(ids) }
    end

    private

    def queue_import(file, filename)
      unless file.read(1024).to_s.include?("%PDF-")
        raise OCR::Error, "Elegí un archivo PDF válido."
      end

      file.rewind
      original_name = File.basename(filename.to_s).presence || "Documento.pdf"
      blob = ActiveStorage::Blob.create_and_upload!(io: file, filename: original_name,
        content_type: "application/pdf", identify: false)
      OcrTask.transaction do
        task = OcrTask.create!(kind: "import", settings: { filename: original_name })
        task.source_upload.attach(blob)
        task
      end
    rescue StandardError
      blob&.purge
      raise
    end

    def import_pdf_body
      filename = URI::DEFAULT_PARSER.unescape(request.headers["X-Pdf-Name"].to_s)
      Tempfile.create(["mesa-ocr-upload", ".pdf"], binmode: true) do |file|
        IO.copy_stream(request.body, file)
        file.rewind
        queue_import(file, filename)
      end
    end
  end
end
