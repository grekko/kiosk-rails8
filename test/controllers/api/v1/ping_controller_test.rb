require "test_helper"

# Pins the API's auth contract (skills/rails-nas-app/reference/api.md, rule 16): 200 with the
# token; a bare 401 to a wrong, same-length, truncated or empty one; 401 to everything when the
# token is unset. authentication_test.rb covers the 401 without a token on every route.
module Api
  module V1
    class PingControllerTest < ActionDispatch::IntegrationTest
      include ApiHelpers

      test "answers 200 to the token" do
        get api_v1_ping_path, headers: api_headers
        assert_response :success
        assert_equal({ "ok" => true }, response.parsed_body)
      end

      test "answers a bare 401 to a wrong, same-length, truncated or empty token" do
        [ API_TOKEN.succ, API_TOKEN[0..-2], "" ].each do |token|
          get api_v1_ping_path, headers: api_headers(token)
          assert_response :unauthorized, "token #{token.inspect}"
          assert_nil response.headers["WWW-Authenticate"]
          assert_empty response.body
        end
      end

      test "answers 401 to everything when the token is unset" do
        with_api_token(nil) do
          get api_v1_ping_path, headers: api_headers
          assert_response :unauthorized
          get api_v1_ping_path, headers: api_headers("")
          assert_response :unauthorized
        end
      end
    end
  end
end
