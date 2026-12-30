require "test_helper"

# ApiParityTest covers the bare 401 of every endpoint without the token, Api::V1::PingControllerTest
# the wrong, truncated, empty and unset ones.
class Api::V1::AuthenticationTest < ActionDispatch::IntegrationTest
  include ApiHelpers
  include RateLimitHelpers

  test "answers a bare 429 after 60 requests, counted across endpoints" do
    with_rate_limit_counter(Api::BaseController) do
      60.times { |i| get(i.even? ? api_v1_clients_path : api_v1_drinks_path, headers: api_headers) }
      assert_response :success

      get api_v1_clients_path, headers: api_headers
      assert_response :too_many_requests
      assert_empty response.body

      # A wrong token: 429 and not 401, because the limit runs before the token check.
      get api_v1_drinks_path, headers: api_headers(ApiHelpers::API_TOKEN.succ)
      assert_response :too_many_requests
    end
  end

  test "the Token scheme is not accepted" do
    get api_v1_clients_path, headers: { "HTTP_AUTHORIZATION" => %(Token token="#{ApiHelpers::API_TOKEN}") }
    assert_response :unauthorized
  end
end
