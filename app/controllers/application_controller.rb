class ApplicationController < ActionController::Base
  protect_from_forgery with: :exception
  before_action :require_local_request
  around_action :with_request_locale

  private

  def with_request_locale(&action)
    requested = params[:locale].to_s
    locale = I18n.available_locales.find { |available| available.to_s == requested }
    I18n.with_locale(locale || I18n.default_locale, &action)
  end

  def require_local_request
    return if request.local?

    head :forbidden
  end
end
