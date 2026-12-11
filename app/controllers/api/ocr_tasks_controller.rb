module Api
  class OcrTasksController < BaseController
    def show
      tasks = project.ocr_tasks
      task = tasks.where.not(kind: "export").or(tasks.pending).or(tasks.expirable_exports).find(params[:id])
      render json: task.summary
    end
  end
end
