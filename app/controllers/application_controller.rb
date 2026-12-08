class ApplicationController < ActionController::Base
  protect_from_forgery with: :exception
  before_action :require_local_request

  private

  def require_local_request
    return if request.local?

    head :forbidden
  end
end
