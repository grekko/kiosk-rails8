require "test_helper"

load Rails.root.join("bin/kiosk-api").to_s unless defined?(KioskApi)

# Kiosk's own commands; test/lib/api_cli_test.rb covers the engine.
class KioskApiTest < ActiveSupport::TestCase
  # Each call is complete but for --confirm, and there is no server: with the mark removed it fails with "No answer from".
  test "a step that can't be undone is refused without --confirm" do
    calls = {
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

  test "a report's file is sent under a name without an extension, beside flat fields" do
    asked = Tempfile.create([ "scan", ".pdf" ]) do |file|
      file.write("%PDF-1.4")
      file.flush
      serve { script("create-report", "--title", "Januar 2026", "--image", file.path, url: it) }
    end

    assert_match %r{\APOST /api/v1/monthly_reports HTTP}, asked
    assert_match(/name="title"\r\n\r\nJanuar 2026\r\n/, asked)
    assert_match(/name="image"; filename="report"/, asked)
  end

  private

  # Always with a made-up token and a local address: never the real login, never production.
  def script(*args, url: "http://127.0.0.1:1", stdin: "")
    env = { "KIOSK_API_URL" => url, "KIOSK_API_TOKEN" => "made-up-token", "http_proxy" => nil, "HTTP_PROXY" => nil }
    Open3.capture3(env, RbConfig.ruby, Rails.root.join("bin/kiosk-api").to_s, *args, stdin_data: stdin)
  end

  # Answers one request on a local port with {}; returns that request.
  def serve
    server = TCPServer.new("127.0.0.1", 0)
    asked = Thread.new do
      raise "no request within 5 s" unless IO.select([ server ], nil, nil, 5) # a refused command sends none
      client = server.accept
      request = +""
      request << client.gets until request.end_with?("\r\n\r\n")
      request << client.read(request[/content-length: (\d+)/i, 1].to_i)
      client.write "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
      client.close
      request
    end
    yield "http://127.0.0.1:#{server.addr[1]}"
    asked.value
  ensure
    server&.close
  end
end
