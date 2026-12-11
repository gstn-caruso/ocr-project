class RecoverOcrJobsJob < ApplicationJob
  def perform
    OCR::Detection.with_lock(wait: false) do
      Project.where(mode: %w[running paused]).find_each(&:track_pending_detection)
    end
    DetectPagesJob.enqueue_pending(recovering: true)

    OcrTask.pending_worker_tasks.find_each do |task|
      RunOcrTaskJob.enqueue_task(task.id)
    end

    OcrTask.expirable_exports.find_each { |task| ExpireExportJob.schedule(task) }
  end
end
