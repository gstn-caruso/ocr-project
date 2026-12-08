module Api
  class DetectionsController < BaseController
    def create
      project.enqueue_detection(payload.fetch("scope"), page_number(payload.fetch("page")))
      DetectPagesJob.perform_later if project.mode == "running"
      render json: project.summary, status: :accepted
    end

    def update
      project.control_detection(payload.fetch("action"))
      DetectPagesJob.perform_later if payload["action"] == "resume" && project.mode == "running"
      render json: project.summary
    end
  end
end
