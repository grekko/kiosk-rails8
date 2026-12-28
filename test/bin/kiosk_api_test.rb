require "test_helper"

load Rails.root.join("bin/kiosk-api").to_s unless defined?(KioskApi)

# Kiosk's own commands; test/lib/api_cli_test.rb covers the engine.
class KioskApiTest < ActiveSupport::TestCase
  # Each call is complete but for --confirm, and there is no server: with the mark removed it fails with "No answer from".
  test "a step that can't be undone is refused without --confirm" do
    file = Rails.root.join("README.md").to_s # any file that exists
    calls = {
      [ "replace-report-image", "4", "--image", file ] => "", [ "replace-order-invoice", "5", "--invoice", file ] => "",
      %w[create-payment 1 --json -] => '{"payment": {"amount_in_cents": 1000}}',
      %w[send-email 42] => "", %w[retry-email 42] => "", %w[schedule-settlement-emails 4] => "",
      %w[delete-settlement 42] => "", %w[delete-position 91] => ""
    }
    assert_equal KioskApi.commands.select { |_name, command| command.confirm }.keys.sort, calls.keys.map(&:first).sort

    calls.each do |args, stdin|
      _out, err, status = script(*args, stdin:)
      assert_equal 1, status.exitstatus, args.inspect
      assert_match "can't be undone", err, args.inspect
    end
  end

  private

  # Always with a made-up token and a local address: never the real login, never production.
  def script(*args, stdin: "")
    env = { "KIOSK_API_URL" => "http://127.0.0.1:1", "KIOSK_API_TOKEN" => "made-up-token" }
    Open3.capture3(env, RbConfig.ruby, Rails.root.join("bin/kiosk-api").to_s, *args, stdin_data: stdin)
  end
end
