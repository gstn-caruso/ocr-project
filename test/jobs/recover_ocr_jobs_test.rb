require "test_helper"

class RecoverOcrJobsTest < ActiveSupport::TestCase
  setup do
    @previous_adapter = ApplicationJob.queue_adapter
    ApplicationJob.queue_adapter = :solid_queue
    @project = Project.create!(fingerprint: "f" * 64, name: "Manual", total: 2)
  end

  teardown do
    ApplicationJob.queue_adapter = @previous_adapter
  end

  test "recovers missing and interrupted jobs without duplicating ready or live claimed jobs" do
    queued_export = @project.ocr_tasks.create!(kind: "export", settings: {})
    RunOcrTaskJob.enqueue_task(queued_export.id)
    active_recognition = @project.ocr_tasks.create!(kind: "recognize", status: "running", settings: {})
    active_claim = claim(RunOcrTaskJob.enqueue_task(active_recognition.id))
    interrupted_comparison = @project.ocr_tasks.create!(kind: "compare", status: "running", settings: {})
    stale_claim = claim(RunOcrTaskJob.enqueue_task(interrupted_comparison.id))
    stale_claim.process.update!(last_heartbeat_at: SolidQueue.process_alive_threshold.ago - 1.second)
    interrupted_import = OcrTask.create!(kind: "import", status: "running", settings: {})
    claim(RunOcrTaskJob.enqueue_task(interrupted_import.id)).failed_with(StandardError.new("Worker stopped"))
    queued_import = OcrTask.create!(kind: "import", settings: {})

    RecoverOcrJobsJob.perform_now

    ready_jobs = SolidQueue::Job.where(id: SolidQueue::ReadyExecution.select(:job_id))
    assert_equal [queued_export.id, interrupted_comparison.id, interrupted_import.id, queued_import.id].sort,
      ready_jobs.pluck(:arguments).map { |data| data.fetch("arguments").sole }.sort
    assert SolidQueue::ClaimedExecution.exists?(active_claim.id)
    assert_no_difference "SolidQueue::Job.count" do
      RecoverOcrJobsJob.perform_now
    end
  end

  test "restores export expiry at the original deadline and queues overdue expiry immediately" do
    completed = @project.ocr_tasks.create!(kind: "export", status: "completed", settings: {},
      result: { filename: "Manual.zip" })
    overdue = @project.ocr_tasks.create!(kind: "export", status: "failed", settings: {}, updated_at: 31.minutes.ago)

    RecoverOcrJobsJob.perform_now

    scheduled = SolidQueue::ScheduledExecution.sole
    assert_equal [completed.id], scheduled.job.arguments.fetch("arguments")
    assert_in_delta completed.updated_at + 30.minutes, scheduled.scheduled_at, 0.001
    assert_equal [overdue.id], SolidQueue::ReadyExecution.sole.job.arguments.fetch("arguments")
    assert_no_difference "SolidQueue::Job.count" do
      RecoverOcrJobsJob.perform_now
    end
  end

  test "leaves paused detection untouched and restores interrupted detection once" do
    @project.update!(mode: "paused", detection_queue: [1, 2])
    RecoverOcrJobsJob.perform_now

    paused_task = @project.ocr_tasks.sole
    assert_equal "paused", paused_task.status
    assert_equal ["paused", [1, 2]], @project.reload.values_at(:mode, :detection_queue)
    assert_empty SolidQueue::Job.all

    running = Project.create!(fingerprint: "e" * 64, name: "En curso", total: 2)
    running.enqueue_detection("page", 2)
    running.start_detection
    RecoverOcrJobsJob.perform_now

    assert_equal ["queued", nil], running.ocr_tasks.sole.values_at(:status, :page_number)
    assert_equal "DetectPagesJob", SolidQueue::ReadyExecution.sole.job.class_name
    assert_equal "paused", paused_task.reload.status
    assert_no_difference "SolidQueue::Job.count" do
      RecoverOcrJobsJob.perform_now
    end
  end

  test "detection can queue its next page while the previous job is still claimed" do
    @project.enqueue_detection("book", 1)
    claim(DetectPagesJob.enqueue_pending)

    assert_no_difference "SolidQueue::Job.count" do
      RecoverOcrJobsJob.perform_now
    end
    assert_difference "SolidQueue::Job.count", 1 do
      DetectPagesJob.enqueue_pending
      DetectPagesJob.enqueue_pending
    end
    assert_equal "DetectPagesJob", SolidQueue::ReadyExecution.sole.job.class_name
  end

  private

  def claim(job)
    worker = SolidQueue::Process.register(name: "worker-#{job.provider_job_id}", kind: "Worker", pid: Process.pid)
    execution = SolidQueue::ReadyExecution.find_by!(job_id: job.provider_job_id)
    SolidQueue::ClaimedExecution.claiming([execution.job_id], worker.id) { execution.destroy! }.sole
  end
end
