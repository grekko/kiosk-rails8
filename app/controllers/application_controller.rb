class ApplicationController < ActionController::Base
  include Authentication
  include ActiveStorage::SetCurrent

  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # A stale page or double submit can fire a state change that no longer applies.
  rescue_from AASM::InvalidTransition do |exception|
    redirect_back_or_to root_path, alert: exception.message
  end
end
