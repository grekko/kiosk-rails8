require "test_helper"

# Pins the API's auth contract (skills/rails-nas-app/reference/api.md, rule 16): 200 with the
# token; a bare 401 without one or with a wrong, same-length, truncated or empty one; 401 to
# everything when the token is unset. An endpoint's own test repeats the 401 without a token
# and, once a second client exists, adds 401 to that client's token.
module Api
  module V1
    class PingControllerTest < ActionDispatch::IntegrationTest
      TOKEN = "test-internal-api-token".freeze

      test "answers 200 to the token" do
        get api_v1_ping_path, headers: bearer(TOKEN)
        assert_response :success
        assert_equal({ "ok" => true }, response.parsed_body)
      end

      test "answers a bare 401 without a token and to a wrong, same-length, truncated or empty one" do
        get api_v1_ping_path
        assert_response :unauthorized
        assert_nil response.headers["WWW-Authenticate"]
        assert_empty response.body

        [ TOKEN.succ, TOKEN[0..-2], "" ].each do |token|
          get api_v1_ping_path, headers: bearer(token)
          assert_response :unauthorized, "token #{token.inspect}"
        end
      end

      test "answers 401 to everything when the token is unset" do
        config = Rails.application.config.x.internal_api
        config.token = nil
        get api_v1_ping_path, headers: bearer(TOKEN)
        assert_response :unauthorized
        get api_v1_ping_path, headers: bearer("")
        assert_response :unauthorized
      ensure
        config.token = TOKEN
      end

      private

      def bearer(token) = { "HTTP_AUTHORIZATION" => "Bearer #{token}" }
    end
  end
end
