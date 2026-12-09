module Api
  class OcrTasksController < BaseController
    def show
      render json: project.ocr_tasks.find(params[:id]).summary(include_result: true)
    end
  end
end
