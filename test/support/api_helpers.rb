module ApiHelpers
  API_TOKEN = "test-internal-api-token".freeze # config/environments/test.rb

  def api_headers(token = API_TOKEN)
    { "HTTP_AUTHORIZATION" => "Bearer #{token}" }
  end

  # Sets the API token for the duration of the block (nil closes the API).
  def with_api_token(token)
    config = Rails.application.config.x.internal_api
    original = config.token
    config.token = token

    yield
  ensure
    config.token = original
  end
end
