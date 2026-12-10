class AdminController < ApplicationController
  before_action :no_store

  def show
    load_dashboard
  end

  def jobs
    load_dashboard
    render partial: "jobs"
  end

  private

  def load_dashboard
    @kinds = t("jobs.kinds").stringify_keys
    @statuses = t("jobs.statuses").stringify_keys
    @filters = params.permit(:kind, :status, :locale)
    scope = OcrTask.where.not(kind: "export").or(OcrTask.pending.where(kind: "export"))
    @counts = scope.group(:status).count
    scope = scope.includes(:project)
    scope = scope.where(kind: @filters[:kind]) if @kinds.key?(@filters[:kind])
    scope = scope.where(status: @filters[:status]) if @statuses.key?(@filters[:status])
    priority = Arel.sql("CASE status WHEN 'running' THEN 0 WHEN 'queued' THEN 1 WHEN 'paused' THEN 2 ELSE 3 END")
    last_page = [scope.count.fdiv(50).ceil, 1].max
    @page = params[:page].to_s.to_i.clamp(1, last_page)
    @jobs = scope.order(priority, id: :desc).offset((@page - 1) * 50).limit(50)
    @more_jobs = @page < last_page
  end
end
