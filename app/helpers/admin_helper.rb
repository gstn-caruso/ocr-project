module AdminHelper
  def job_color(status)
    {
      "queued" => "queued", "running" => "busy", "paused" => "paused",
      "completed" => "approved", "failed" => "error"
    }[status]
  end

  def job_phase(task)
    case task.kind
    when "detect"
      t("jobs.phases.detecting", page: task.page_number) if task.running? && task.page_number
    when "export"
      return t("jobs.phases.verifying") if task.phase == "verifying"
      return t("jobs.phases.rendering") if task.phase == "rendering"
      return t("jobs.phases.packaging") if task.phase == "packaging"

      t("jobs.phases.preparing")
    when "recognize"
      t(task.phase == "verifying" ? "jobs.phases.verifying" : "jobs.phases.recognizing")
    when "compare"
      t("jobs.phases.comparing")
    when "import"
      t("jobs.phases.importing")
    end
  end

  def format_job_time(time)
    time.strftime(t("admin.datetime_format"))
  end
end
