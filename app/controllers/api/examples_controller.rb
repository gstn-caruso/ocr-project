module Api
  class ExamplesController < BaseController
    def create
      case payload["action"]
      when "save"
        project.save_example(page_number(payload.fetch("page")))
        render json: project.summary
      when "apply"
        render json: { changed: project.apply_examples }
      else
        raise OCR::Error, "Acción desconocida."
      end
    end
  end
end
