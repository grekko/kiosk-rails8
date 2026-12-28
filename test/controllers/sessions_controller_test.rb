require "test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  include RateLimitHelpers

  setup { @user = User.take }

  test "an admin page sends a visitor without a session to the login" do
    get root_path
    assert_redirected_to new_session_path

    post session_path, params: { email_address: @user.email_address, password: "password" }
    assert_redirected_to root_url
    assert cookies[:session_id]
  end

  test "create with invalid credentials" do
    post session_path, params: { email_address: @user.email_address, password: "wrong" }

    assert_redirected_to new_session_path
    assert_nil cookies[:session_id]
  end

  test "after 10 attempts in 3 minutes the right password is refused too" do
    with_rate_limit_counter(SessionsController) do
      10.times { post session_path, params: { email_address: @user.email_address, password: "wrong" } }
      post session_path, params: { email_address: @user.email_address, password: "password" }
    end

    assert_redirected_to new_session_path
    assert_equal "Try again later.", flash[:alert]
    assert_nil cookies[:session_id]
  end

  test "destroy" do
    sign_in_as(User.take)

    delete session_path

    assert_redirected_to new_session_path
    assert_empty cookies[:session_id]
  end
end
