require "test_helper"

# Blueprint rails-nas-app: proves config/initializers/sentry.rb scrubs before anything leaves.
# The event is built with the real SENTRY_CONFIGURE, so removing a setting makes a test fail.
class SentryScrubTest < ActiveSupport::TestCase
  UUID = "0b9c5f0e-6a4e-4a53-9a6f-2f6d5b1c7a11"

  def build_event(exception = RuntimeError.new("no mail to a@b.de"))
    config = Sentry::Configuration.new.tap do |c|
      c.dsn = "http://k@localhost/1"
      SENTRY_CONFIGURE.call(c)
    end
    event = Sentry::Client.new(config).event_from_exception(exception)
    event.rack_env = Rack::MockRequest.env_for(
      "https://kiosk.test/external/client/#{UUID}?email=c@d.de",
      "REMOTE_ADDR" => "203.0.113.77", "HTTP_CF_CONNECTING_IP" => "203.0.113.77", "HTTP_COOKIE" => "a=canary",
      "HTTP_USER_AGENT" => "canary-agent", "HTTP_REFERER" => "https://kiosk.test/external/client/#{UUID}"
    )
    event.transaction = "/external/client/#{UUID}"
    [ event, config ]
  end

  test "replaces emails in strings" do
    assert_equal "mail [email] failed", SENTRY_SCRUB.call("mail anna.b+x@example.co.uk failed")
  end

  test "replaces an IBAN inside a file name" do
    assert_equal "Statement_[iban]_2026.pdf", SENTRY_SCRUB.call("Statement_DE89370400440532013000_2026.pdf")
  end

  test "replaces the token of links that work without a login" do
    assert_equal "/external/[filtered]?x=1", SENTRY_SCRUB.call("/external/client/#{UUID}?x=1")
    assert_equal "GET /external/[filtered]", SENTRY_SCRUB.call("GET /external/settlement_tracking/eyJfcmFpbHMi--abc")
    assert_equal "/rails/active_storage/[filtered]", SENTRY_SCRUB.call("/rails/active_storage/disk/tok/Scan_Max.pdf")
  end

  test "scrubs nested hashes and arrays" do
    scrubbed = SENTRY_SCRUB.call({ to: [ "a@b.de", { cc: "c@d.de" } ], n: 1 })
    assert_equal({ to: [ "[email]", { cc: "[email]" } ], n: 1 }, scrubbed)
  end

  test "leaves nil and non-strings unchanged" do
    assert_nil SENTRY_SCRUB.call(nil)
    assert_equal 42, SENTRY_SCRUB.call(42)
    assert_equal :sym, SENTRY_SCRUB.call(:sym)
  end

  test "an event built with the real config carries no personal data" do
    event, config = build_event
    event.breadcrumbs = Sentry::BreadcrumbBuffer.new(10).tap do |buffer|
      buffer.record Sentry::Breadcrumb.new(
        message: "login c@d.de",
        data: { "path" => "/tmp/Statement_DE89370400440532013000_2026.pdf", "location" => "/external/client/#{UUID}" }
      )
    end

    json = config.before_send.call(event, {}).to_h.to_json

    [ UUID, "203.0.113.77", "canary", "a@b.de", "c@d.de", "DE89370400440532013000" ].each do |secret|
      assert_not_includes json, secret
    end
    assert_includes json, "no mail to [email]"
    assert_includes json, "Statement_[iban]_2026.pdf"
  end

  test "request headers are not sent" do
    event, config = build_event
    assert_empty config.before_send.call(event, {}).to_h.dig(:request, :headers).to_h
  end

  test "param filtering covers the sensitive params" do
    # Rails compiles filter_parameters into one regexp after the first request: test what the filter does.
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    filtered = filter.filter(SENTRY_PII_PARAMS.index_with { "secret-value" })
    assert_equal [ "[FILTERED]" ], filtered.values.uniq
    assert_includes SENTRY_PII_PARAMS, "access_uuid"
  end

  test "before_send drops events from a failed bin/rails runner" do
    event, config = build_event
    event.tags[:source] = "runner"
    assert_nil config.before_send.call(event, {})
  end

  test "Sentry is not initialized outside production" do
    assert_not Sentry.initialized?
  end
end
