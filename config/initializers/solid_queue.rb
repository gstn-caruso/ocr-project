SolidQueue.on_start do
  Rails.application.executor.wrap { RecoverOcrJobsJob.perform_now }
end
