threads_count = Integer(ENV.fetch("RAILS_MAX_THREADS", 5))
threads threads_count, threads_count

bind "tcp://127.0.0.1:#{ENV.fetch("OCR_PORT", 4567)}"
plugin :tmp_restart
pidfile ENV["PIDFILE"] if ENV["PIDFILE"]

after_booted do
  Rails.application.executor.wrap do
    DetectPagesJob.perform_later if Project.running.exists?
  end
end
