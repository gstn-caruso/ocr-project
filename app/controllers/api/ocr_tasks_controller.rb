module Api
  class OcrTasksController < BaseController
    def show
      task = project.ocr_tasks.find(params[:id])
      if task.kind == "export" && task.settings.key?("key")
        raise ActiveRecord::RecordNotFound, "La descarga ya no está disponible."
      end

      render json: task.summary
    end
  end
end
