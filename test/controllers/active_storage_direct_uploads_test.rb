require "test_helper"

class ActiveStorageDirectUploadsTest < ActionDispatch::IntegrationTest
  BLOB = { blob: { filename: "a.txt", byte_size: 5, checksum: Digest::MD5.base64digest("hello"), content_type: "text/plain" } }.freeze

  test "a direct upload needs a login" do
    assert_no_difference "ActiveStorage::Blob.count" do
      post rails_direct_uploads_path, params: BLOB, as: :json
    end
    assert_redirected_to new_session_path

    sign_in_as users(:one)
    assert_difference "ActiveStorage::Blob.count" do
      post rails_direct_uploads_path, params: BLOB, as: :json
    end
    assert_response :success
  end
end
