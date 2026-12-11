module Api
  class BaseController < ApplicationController
    wrap_parameters false
    before_action :require_same_origin
    before_action :no_store

    rescue_from ActionController::InvalidAuthenticityToken do
      render json: { error: "La solicitud no es válida. Actualizá el editor y volvé a intentar." }, status: :forbidden
    end

    rescue_from ActiveRecord::RecordNotFound do |error|
      render json: { error: error.message }, status: :not_found
    end

    rescue_from OCR::Error, KeyError, ActionController::ParameterMissing,
      ActionDispatch::Http::Parameters::ParseError do |error|
      render json: { error: error.message }, status: :unprocessable_content
    end

    rescue_from OCR::Conflict do |error|
      render json: { error: error.message }, status: :conflict
    end

    rescue_from SolidQueue::Job::EnqueueError do
      render json: { error: t("jobs.errors.unavailable") }, status: :service_unavailable
    end

    private

    def require_same_origin
      site = request.get_header("HTTP_SEC_FETCH_SITE")
      return if !%w[cross-site same-site].include?(site) && (request.origin.nil? || request.origin == request.base_url)

      render json: { error: "El editor solo acepta solicitudes del mismo origen." }, status: :forbidden
    end

    def project
      @project ||= Project.find_by(fingerprint: params[:project_id] || params[:id]) ||
        raise(ActiveRecord::RecordNotFound, "El proyecto no existe.")
    end

    def page_number(value)
      Integer(value.to_s, 10)
    rescue ArgumentError
      raise OCR::Error, "El número de página no es válido."
    end

    def payload
      request.request_parameters
    end
  end
end
