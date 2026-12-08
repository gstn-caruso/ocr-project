module Api
  class ProjectsController < BaseController
    def index
      render json: { projects: Project.order(updated_at: :desc).map(&:summary) }
    end

    def show
      render json: project.summary.merge(index: project.page_index)
    end

    def create
      upload = params[:pdf]
      project = if upload.is_a?(ActionDispatch::Http::UploadedFile)
        OCR::ProjectImport.from_pdf(upload.tempfile, upload.original_filename)
      elsif request.media_type == "application/pdf"
        import_pdf_body
      else
        raise OCR::Error, "Elegí un archivo PDF válido."
      end
      render json: project.summary, status: :created
    end

    def destroy_many
      ids = payload["ids"]
      unless ids.is_a?(Array) && ids.any? && ids.all? { |id| id.is_a?(String) && id.match?(/\A[a-f0-9]{64}\z/) }
        raise OCR::Error, "Elegí los proyectos que querés eliminar."
      end

      render json: { deleted: OCR::ProjectFiles.delete_projects(ids) }
    end

    private

    def import_pdf_body
      filename = URI::DEFAULT_PARSER.unescape(request.headers["X-Pdf-Name"].to_s)
      Tempfile.create(["mesa-ocr-upload", ".pdf"], binmode: true) do |file|
        IO.copy_stream(request.body, file)
        file.rewind
        OCR::ProjectImport.from_pdf(file, filename)
      end
    end
  end
end
