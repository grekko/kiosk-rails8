require "minitest/autorun"
require "json"
require "open3"
require "rbconfig"
require "socket"
require "tmpdir"
require "zlib"
require_relative "../../lib/api_cli"

# The engine of bin/*-api, run as a Session runs it: a script of its own, here with a made-up app and token against a
# local server. Copied from the Blueprint rails-nas-app like the engine: change it there, never here. What only this
# app's commands do is tested beside its bin/*-api. Plain Minitest, no Rails: `ruby test/lib/api_cli_test.rb` works too.
class ApiCliTest < Minitest::Test
  # No parallelize_me! here: Rails replaces Minitest's parallel executor with its own, which drops this class's tests
  # without a word unless Rails itself runs in parallel (50 tests or fewer: it doesn't).

  ENGINE = File.expand_path("../../lib/api_cli.rb", __dir__)
  NOWHERE = "http://127.0.0.1:1".freeze # nothing listens there

  # DEMO_DEFAULT stands in for the app's real address
  SCRIPT = <<~RUBY.freeze
    require #{ENGINE.inspect}

    ApiCli.new(app: "demo-app", url: ENV.fetch("DEMO_DEFAULT"),
      options: { status: "open or done", due_from: "YYYY-MM-DD", all: "the old ones too", note: "text", sheet: "CSV file", dry_run: "x" },
      switches: %i[all], arguments: { date: /\\d{4}-\\d\\d-\\d\\d/ }, about: "About the demo.", notes: "Notes on the demo.",
      commands: {
        "items" => ApiCli.get("/items", "every item", options: %i[status due_from all]),
        "item" => ApiCli.get("/items/:id", "one item"),
        "day" => ApiCli.get("/days/:date", "one day"),
        "update-item" => ApiCli.patch("/items/:id", "changes an item", body: '{"note": "x"}'),
        "close-item" => ApiCli.post("/items/:id/close", "closes an item", options: %i[note all]),
        "delete-item" => ApiCli.delete("/items/:id", "deletes an item", confirm: true),
        "try-import" => ApiCli.post("/import", "checks a sheet", files: { sheet: "sheet.csv" }, options: %i[note dry_run], fields: { dry_run: true }),
        "import" => ApiCli.post("/import", "imports a sheet", files: { sheet: "sheet.csv" }, fields: { dry_run: false }, confirm: true),
        "pdf" => ApiCli.get("/items/:id/pdf", "saves the PDF", download: "application/pdf")
      }).run(ARGV)
  RUBY

  def setup
    @dir = Dir.mktmpdir
    @script = write("demo-app-api", SCRIPT)
    @keychain_log = File.join(@dir, "keychain.log")
    # A stand-in login under a temporary HOME: no test reaches the real Keychain. Empty DEMO_KEYCHAIN: no such login.
    FileUtils.mkdir_p(File.join(@dir, ".claude/skills/access"))
    File.chmod(0o755, write(".claude/skills/access/login", %(#!/bin/sh\necho "$@" >> "#{@keychain_log}"\n[ -z "$DEMO_LOGIN_LINE" ] || echo "$DEMO_LOGIN_LINE" >&2\n[ -n "$DEMO_KEYCHAIN" ] || { echo "login: no Keychain item $2, or it is locked" >&2; exit 1; }\nprintf '%s\\n' "$DEMO_KEYCHAIN"\n)))
  end

  def teardown = FileUtils.remove_entry(@dir)

  def test_a_read_sends_the_token_as_a_header_and_its_options_as_the_query
    asked = serve("200 OK", '{"a":1}') do |url|
      out, err, status = cli("items", "--status", "open now", "--due-from", "-1", "--all", url:)
      assert status.success?, err
      assert_equal({ "a" => 1 }, JSON.parse(out))
      assert_equal "Target: #{url} (DEMO_APP_API_URL)\n", err
    end
    assert_match %r{\AGET /api/v1/items\?status=open\+now&due_from=-1&all=true HTTP}, asked
    assert_match(/^Authorization: Bearer made-up-token\r$/, asked)
    assert_match(%r{^Accept: application/json\r$}, asked)
  end

  def test_a_write_sends_its_options_or_its_json_as_the_body
    asked = serve("200 OK", "{}") { cli("close-item", "7", "--note", "done", "--all", url: it) }
    assert_match %r{\APOST /api/v1/items/7/close HTTP}, asked
    assert asked.end_with?('{"note":"done","all":true}'), asked

    asked = serve("200 OK", "{}") { cli("close-item", "7", url: it) }
    assert asked.end_with?("\r\n\r\n"), "no option, no body"

    asked = serve("200 OK", "{}") { cli("update-item", "7", "--json", "-", url: it, stdin: '{"note": null}') }
    assert_match %r{\APATCH /api/v1/items/7 HTTP}, asked
    assert asked.end_with?('{"note":null}'), asked
  end

  def test_an_upload_sends_the_fixed_fields_and_keeps_the_local_name_to_itself
    sheet = write("Geheim.csv", "a;b\n1;ü\n")
    { [ "try-import", "--note", "x", "--dry-run", "false" ] => "true", [ "import", "--confirm" ] => "false" }.each do |command, dry_run|
      asked = serve("200 OK", "{}") { cli(*command, "--sheet", sheet, url: it) }
      assert_match %r{^Content-Type: multipart/form-data; boundary=}i, asked
      assert_match(/name="dry_run"\r\n\r\n#{dry_run}\r\n/, asked)
      assert_match(/name="sheet"; filename="sheet.csv"/, asked)
      assert_includes asked.b, File.binread(sheet)
      refute_includes asked, "Geheim"
      assert_equal command.include?("--note"), asked.include?(%(name="note"\r\n\r\nx\r\n))
    end
  end

  def test_a_download_is_saved_and_only_as_the_type_it_should_be
    file = File.join(@dir, "x.pdf")
    asked = serve("200 OK", "%PDF-1.4 \xFF".b, type: "application/pdf") do |url|
      out, _err, status = cli("pdf", "7", "-o", file, url:)
      assert status.success?
      assert_equal({ "saved" => file, "bytes" => 10 }, JSON.parse(out))
      assert_equal "%PDF-1.4 \xFF".b, File.binread(file)
    end
    assert_match(%r{^Accept: application/pdf\r$}, asked)

    File.delete(file)
    serve("200 OK", "Wartung", type: "text/html") { |url| assert_failure(/HTTP 200, but the answer isn't application\/pdf/, "pdf", "7", "-o", file, url:) }
    serve("422 Unprocessable", '{"errors":["no hours"]}') { |url| assert_failure(/HTTP 422.*no hours/m, "pdf", "7", "-o", file, url:) }
    refute_path_exists file
    serve("200 OK", "%PDF", type: "application/pdf") { |url| assert_failure(/^Not saved: /, "pdf", "7", "-o", "#{@dir}/gone/x.pdf", url:) }
  end

  # Refused with the Keychain unread and nothing sent: DEMO_DEFAULT is a server that would answer.
  def test_a_step_that_cannot_be_undone_needs_confirm
    server = TCPServer.new("127.0.0.1", 0)
    default = "http://127.0.0.1:#{server.addr[1]}"
    _out, err, status = cli("delete-item", "7", url: nil, token: nil, default:)
    assert_equal 1, status.exitstatus
    assert_match(/\Adelete-item can't be undone: add --confirm only when the Main Operator asked for exactly this step\. Nothing was sent\./, err)
    assert_equal :wait_readable, server.accept_nonblock(exception: false)
    refute_path_exists @keychain_log

    asked = serve("204 No Content", "") do |url|
      out, _err, status = cli("delete-item", "7", "--confirm", url:)
      assert_equal [ 0, { "status" => 204 } ], [ status.exitstatus, JSON.parse(out) ]
    end
    assert_match %r{\ADELETE /api/v1/items/7 HTTP}, asked
    refute_match(/confirm/, asked)

    out, = cli("--help")
    assert_equal [ "delete-item", "import" ], out.scan(/^  (\S+).*\n +CAN'T BE UNDONE: /).flatten
  ensure
    server&.close
  end

  def test_refuses_what_it_does_not_know_before_it_sends_anything
    [ [], %w[nope], %w[item], %w[item 1/../2], %w[item 7x], [ "item", "7\n8" ], %w[day 7], %w[day 2030-01-01x], %w[items 1], %w[item 1 2],
      %w[item 7 --status open], %w[items --stat open], %w[items --status], %w[items --confirm], %w[close-item 7 --confirm], %w[item 7 --output x],
      %w[pdf 7], %w[update-item 7], %w[items --json /dev/null], %w[update-item 7 --json /no/such/file], %w[try-import --sheet /no/such/file.csv] ].each do |args|
      assert_failure(/--help lists the commands\.\n\z/, *args)
    end
    assert_failure(/\Aitems doesn't take --confirm\./, "items", "--confirm")
    refute_match(/Geheim/, assert_failure(/--json isn't valid JSON/, "update-item", "7", "--json", "-", stdin: '{"note": Geheim'))
  end

  def test_an_argument_has_the_pattern_of_its_name
    assert_match "GET /api/v1/days/2030-01-31 HTTP", serve("200 OK", "{}") { cli("day", "2030-01-31", url: it) }
  end

  def test_a_command_list_that_contradicts_itself_is_refused
    { { "a" => ApiCli.get("/a", "a", options: %i[b]) } => /no help for b/,
      { "a" => ApiCli.post("/a", "a", body: "{}", fields: { b: 1 }) } => /a body excludes/,
      { "a" => ApiCli.get("/a/:id/b/:date", "a") } => /one argument/ }.each do |commands, message|
      assert_match message, assert_raises(ArgumentError) { ApiCli.new(app: "x", url: NOWHERE, commands:) }.message
    end
    assert_match(/confirm is the engine's own/, assert_raises(ArgumentError) { ApiCli.new(app: "x", url: NOWHERE, commands: {}, options: { confirm: "x" }) }.message)
  end

  def test_help_holds_the_apps_own_lines
    out, _err, status = cli("--help")
    assert status.success?
    [ "Usage: bin/demo-app-api COMMAND", "About the demo.", "Notes on the demo.", "  day DATE\n", "  --due-from ", "  pdf ID --output FILE\n",
      "  update-item ID --json FILE|-\n      changes an item\n      {\"note\": \"x\"}\n", "DEMO_APP_API_URL and DEMO_APP_API_TOKEN" ].each { assert_includes out, it }
    refute_match(/\n{3}/, out)
  end

  def test_umlauts_go_through_in_both_directions_whatever_the_locale
    [ { "LC_ALL" => "C" }, { "LC_ALL" => nil, "LC_CTYPE" => nil, "LANG" => nil } ].each do |env|
      [ [ "-", '{"note": "für März"}' ], [ write("body.json", '{"note": "für März"}'), "" ] ].each do |source, stdin|
        asked = serve("200 OK", '{"note":"geändert"}') do |url|
          out, _err, status = cli("update-item", "7", "--json", source, url:, stdin:, env:)
          assert status.success?
          assert_equal "geändert", JSON.parse(out)["note"]
        end
        assert asked.b.end_with?('{"note":"für März"}'.b)
      end
      serve("422 Unprocessable", '{"errors":["Beträge fehlen"]}') { |url| assert_failure(/Beträge fehlen/, "items", url:, env:) }
      assert_failure(/Unknown command: löschen/, "löschen", env:)
    end
  end

  def test_a_number_too_large_for_json_is_one_line_not_a_backtrace
    assert_failure(/\A--json has a number too large to send\.\nbin\/demo-app-api --help lists the commands\.\n\z/,
                   "update-item", "7", "--json", "-", stdin: '{"betrag": 1e999}')
  end

  def test_what_is_not_utf_8_is_refused_without_showing_it
    [ [ "-", "{\"note\": \"Geheim f\xFCr\"}" ], [ write("latin1.json", "{\"note\": \"Geheim f\xFCr\"}"), "" ] ].each do |source, stdin|
      refute_match(/Geheim/, assert_failure(/\A--json isn't valid JSON\.\n/, "update-item", "7", "--json", source, stdin:))
    end
    refute_match(/Geheim/, assert_failure(/\AAn argument isn't valid UTF-8\.\n/, "close-item", "7", "--note", "Geheim\xFC".b))
  end

  def test_anything_but_2xx_ends_with_1_and_the_errors_without_the_token_or_the_query
    [ [ "422 Unprocessable", '{"errors":["no such day"]}', /HTTP 422.*no such day/m ], [ "302 Found", "", /HTTP 302/ ], [ "401 Unauthorized", "", /HTTP 401/ ],
      [ "500 Error", "Wartung", /HTTP 500\nWartung/ ] ].each do |answer, body, expected|
      serve(answer, body) { |url| refute_match(/Geheim|made-up-token/, assert_failure(expected, "items", "--status", "Geheim", url:)) }
    end
    refute_match(/Geheim|made-up-token/, assert_failure(/No answer from 127\.0\.0\.1:1 \(/, "items", "--status", "Geheim"))
  end

  def test_a_2xx_that_is_not_json_fails
    serve("200 OK", "Wartung") { |url| assert_failure(/HTTP 200, but the answer isn't JSON\.\n\z/, "items", url:) }
  end

  def test_an_answer_that_is_not_readable_http_ends_in_one_line_and_is_not_asked_for_twice
    { "Unsinn\r\n\r\n" => "Net::HTTPBadResponse", "HTTP/1.1 200 OK\r\nContent-Length: viel\r\n\r\n{}" => "Net::HTTPHeaderSyntaxError",
      "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nContent-Length: 6\r\n\r\nkaputt" => "Zlib::", "" => "EOFError" }.each do |raw, error|
      serve(raw:) { |url| assert_failure(/^No answer from 127\.0\.0\.1:\d+ \(#{error}.*\)\.\n\z/, "items", url:) }
    end
  end

  # Only once the request was on its way: a refused connection never got there.
  def test_no_answer_to_a_write_says_that_it_may_have_gone_through
    maybe = / The write may have gone through: check before you repeat it\.\n\z/
    [ %w[close-item 7], %w[delete-item 7 --confirm], [ "update-item", "7", "--json", "-" ] ].each do |args|
      serve(raw: "") { |url| assert_failure(maybe, *args, url:, stdin: "{}") }
      refute_match maybe, assert_failure(/^No answer from 127\.0\.0\.1:1 \(Errno::ECONNREFUSED\)\.\n\z/, *args, stdin: "{}")
    end
  end

  # A gateway that gives up answers with a page of its own; an app's own error is JSON and says what happened.
  def test_a_gateways_error_to_a_write_says_that_it_may_have_gone_through
    maybe = /The write may have gone through: check before you repeat it\./
    page = [ "524 A Timeout Occurred", "524: A timeout occurred" ]
    serve(*page, type: "text/html") { |url| assert_failure(/^HTTP 524\n524: A timeout occurred\n#{maybe}\n\z/, "close-item", "7", url:) }
    serve(*page, type: "text/html") { |url| refute_match maybe, assert_failure(/HTTP 524/, "items", url:) }
    serve("503 Unavailable", '{"errors":["nothing changed"]}') { |url| refute_match maybe, assert_failure(/HTTP 503.*nothing changed/m, "close-item", "7", url:) }
  end

  def test_an_address_without_http_or_an_empty_one_ends_in_one_line
    [ "", "127.0.0.1:3987", "localhost:3987", "http://", "http://a b" ].each do |url|
      assert_failure(/\ADEMO_APP_API_URL isn't an address with http:\/\/ or https:\/\/\.\n\z/, "items", url:)
    end
  end

  def test_the_keychains_token_goes_to_the_default_address_and_to_no_other
    asked = serve("200 OK", "{}") do |default|
      _out, err, status = cli("items", url: nil, token: nil, default:, env: { "DEMO_KEYCHAIN" => "keychain-token", "DEMO_LOGIN_LINE" => "login: signed out" })
      assert_equal [ true, "login: signed out\n" ], [ status.success?, err ]
    end
    assert_match(/^Authorization: Bearer keychain-token\r$/, asked)
    assert_equal "read demo-app-api-token\n", File.read(@keychain_log)

    File.delete(@keychain_log)
    [ nil, "" ].each do |token|
      assert_failure(/the login's token only goes to http:\/\/127\.0\.0\.1:1\./, "items", token:, env: { "DEMO_KEYCHAIN" => "keychain-token" })
    end
    refute_path_exists @keychain_log

    assert_failure(/\Alogin: no Keychain item demo-app-api-token, or it is locked\nSet DEMO_APP_API_TOKEN, or add the login \(docs\/api\.md\)\./, "items", url: nil, token: nil)
    File.delete(File.join(@dir, ".claude/skills/access/login"))
    assert_failure(/No login command here: set DEMO_APP_API_TOKEN\./, "items", url: nil, token: nil)
  end

  private

  def write(name, text) = File.join(@dir, name).tap { File.binwrite(it, text) }

  # Runs the script as a Session does, without this process's gems. nil for url or token: the variable is unset.
  def cli(*args, url: NOWHERE, token: "made-up-token", default: NOWHERE, stdin: "", env: {})
    env = { "HOME" => @dir, "DEMO_KEYCHAIN" => nil, "RUBYOPT" => nil, "RUBYLIB" => nil, "BUNDLE_GEMFILE" => nil,
            "http_proxy" => nil, "HTTP_PROXY" => nil, "DEMO_DEFAULT" => default, "DEMO_APP_API_URL" => url, "DEMO_APP_API_TOKEN" => token, **env }
    out, err, status = Open3.capture3(env, RbConfig.ruby, @script, *args, stdin_data: stdin)
    [ out.force_encoding("UTF-8"), err.force_encoding("UTF-8"), status ]
  end

  def assert_failure(message, *args, **rest)
    out, err, status = cli(*args, **rest)
    assert_equal [ 1, "" ], [ status.exitstatus, out ], args.inspect
    assert_match message, err, args.inspect
    err
  end

  # Answers one request on a local port; returns that request.
  def serve(status = nil, body = "", type: "application/json", raw: nil)
    raw ||= "HTTP/1.1 #{status}\r\nContent-Type: #{type}\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n".b + body.b
    server = TCPServer.new("127.0.0.1", 0)
    asked = Thread.new do
      client = server.accept
      request = +""
      request << client.gets until request.end_with?("\r\n\r\n")
      request << client.read(request[/content-length: (\d+)/i, 1].to_i)
      client.write raw
      client.close
      request
    end
    yield "http://127.0.0.1:#{server.addr[1]}"
    assert asked.join(5), "nothing was sent"
    asked.value
  ensure
    asked&.kill
    server&.close
  end
end
