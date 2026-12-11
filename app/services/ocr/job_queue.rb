module OCR
  module JobQueue
    def self.enqueue_once(job_class, *arguments, wait_until: nil, include_claimed: true)
      lock = ProjectFiles.lock("job-enqueue-#{Rails.env}")
      lock.flock(File::LOCK_EX)
      return if job_class.queue_adapter_name == "solid_queue" && active?(job_class, arguments, include_claimed)
      return unless yield

      job_class.set(wait_until: wait_until).perform_later(*arguments)
    ensure
      lock&.close
    end

    def self.active?(job_class, arguments, include_claimed)
      jobs = SolidQueue::Job.where(class_name: job_class.name, finished_at: nil)
        .where("json_extract(arguments, '$.arguments') = ?", arguments.to_json)
      executions = jobs.where(id: SolidQueue::ReadyExecution.select(:job_id))
        .or(jobs.where(id: SolidQueue::ScheduledExecution.select(:job_id)))
        .or(jobs.where(id: SolidQueue::BlockedExecution.select(:job_id)))
      if include_claimed
        live_workers = SolidQueue::Process.where(last_heartbeat_at: SolidQueue.process_alive_threshold.ago..)
        claims = SolidQueue::ClaimedExecution.where(process_id: live_workers.select(:id))
        executions = executions.or(jobs.where(id: claims.select(:job_id)))
      end
      executions.exists?
    rescue ActiveRecord::ActiveRecordError => error
      raise SolidQueue::Job::EnqueueError, error.message
    end
    private_class_method :active?
  end
end
