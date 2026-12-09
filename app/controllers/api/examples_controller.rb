module Api
  class ExamplesController < BaseController
    def create
      case payload["action"]
      when "save"
        project.save_example(page_number(payload.fetch("page")))
        render json: project.summary
      when "apply"
        task = project.with_lock do
          project.ocr_tasks.pending.find_by(kind: "apply_examples") ||
            project.ocr_tasks.create!(kind: "apply_examples", settings: {})
        end
        task.enqueue if task.previously_new_record?
        render json: task.summary, status: :accepted
      else
        raise OCR::Error, "Acción desconocida."
      end
    end
  end
end
