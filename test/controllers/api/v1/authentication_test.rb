require "test_helper"

# docs/api.md, rule 16 of the Blueprint's api.md: every endpoint answers a bare 401 without
# the token. Api::V1::PingControllerTest covers the wrong, truncated, empty and unset ones.
class Api::V1::AuthenticationTest < ActionDispatch::IntegrationTest
  include ApiHelpers

  test "every endpoint answers a bare 401 without a token" do
    routes = Rails.application.routes.routes.select { it.path.spec.to_s.start_with?("/api/v1/") }
    assert_operator routes.size, :>, 10

    routes.each do |route|
      path = route.path.spec.to_s.delete_suffix("(.:format)").gsub(/:\w+/, "1")
      process route.verb.downcase.to_sym, path

      assert_response :unauthorized, "#{route.verb} #{path}"
      assert_empty response.body
    end
  end

  test "answers a bare 429 after 60 requests, counted across endpoints" do
    60.times { |i| get(i.even? ? api_v1_clients_path : api_v1_drinks_path, headers: api_headers) }
    assert_response :success

    get api_v1_clients_path, headers: api_headers
    assert_response :too_many_requests
    assert_empty response.body

    get api_v1_drinks_path, headers: api_headers
    assert_response :too_many_requests
  end

  test "the Token scheme is not accepted" do
    get api_v1_clients_path, headers: { "HTTP_AUTHORIZATION" => %(Token token="#{ApiHelpers::API_TOKEN}") }
    assert_response :unauthorized
  end
end
