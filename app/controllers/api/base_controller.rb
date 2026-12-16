module Api
  # Base class of the JSON API (skills/rails-nas-app/reference/api.md).
  #
  # Deliberately NOT an ApplicationController subclass: no login redirect
  # (useless to a script), no session, no CSRF token. Each client
  # authenticates with its own bearer token, named by #expected_token, so
  # tokens rotate and leak independently.
  class BaseController < ActionController::API
    # Throttle before authenticating, so a guessed or leaked token can't be
    # tried or used at speed. `scope:` makes it one counter for the whole API;
    # without it Rails keys the counter by controller, giving every endpoint its own 60.
    rate_limit to: 60, within: 1.minute, scope: :api, with: -> { head :too_many_requests }

    before_action :require_api_token

    private

    # Fail closed: a blank token answers 401 to everything. Bare 401, no
    # WWW-Authenticate. secure_compare is constant-time and returns false on a
    # length mismatch.
    def require_api_token
      expected = expected_token
      return if expected.present? && ActiveSupport::SecurityUtils.secure_compare(bearer_token, expected)

      head :unauthorized
    end

    # Each client's controller names its token; nil (this default) closes it.
    def expected_token = nil

    def bearer_token = request.authorization.to_s[/\ABearer (.+)\z/i, 1].to_s
  end
end
