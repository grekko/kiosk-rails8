# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc, :signed_
]

# A redirect to a login-free link (tracking mail to client page, Active Storage blob) would log it; the whole redirect is replaced.
Rails.application.config.filter_redirect << %r{/external/|/rails/active_storage/}

# Rails' filtered_path only filters the query string; the uuid and tracking token sit in the path.
# SENTRY_LINK_REGEX (config/initializers/sentry.rb) is the one pattern for login-free links.
ActionDispatch::Request.prepend(Module.new do
  def filtered_path = super.gsub(SENTRY_LINK_REGEX, '\1[FILTERED]')
end)
