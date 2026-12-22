require "test_helper"

# Blueprint rails-nas-app: proves config/initializers/sentry.rb scrubs before anything leaves.
class SentryScrubTest < ActiveSupport::TestCase
  test "replaces emails in strings" do
    assert_equal "mail [email] failed", SENTRY_SCRUB.call("mail anna.b+x@example.co.uk failed")
  end

  test "replaces an IBAN inside a file name" do
    assert_equal "Statement_[iban]_2026.pdf", SENTRY_SCRUB.call("Statement_DE89370400440532013000_2026.pdf")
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

  test "before_send scrubs the message, exception values and breadcrumb message and data" do
    exception = Struct.new(:value).new("no user a@b.de")
    crumb = Sentry::Breadcrumb.new(
      message: "login c@d.de",
      data: { "path" => "/tmp/Statement_DE89370400440532013000_2026.pdf", "to" => [ "e@f.de" ] }
    )
    event = Struct.new(:message, :exception, :breadcrumbs, :tags)
      .new("capture_message g@h.de", Struct.new(:values).new([ exception ]), [ crumb ], { source: "application.active_job" })

    assert_same event, SENTRY_BEFORE_SEND.call(event, {})
    assert_equal "capture_message [email]", event.message
    assert_equal "no user [email]", exception.value
    assert_equal "login [email]", crumb.message
    assert_equal({ "path" => "/tmp/Statement_[iban]_2026.pdf", "to" => [ "[email]" ] }, crumb.data)
  end

  test "before_send drops events from a failed bin/rails runner" do
    assert_nil SENTRY_BEFORE_SEND.call(Struct.new(:tags).new({ source: "runner" }), {})
    assert_nil SENTRY_BEFORE_SEND.call(Struct.new(:tags).new({ source: "application.runner.railties" }), {})
  end

  test "Sentry is not initialized outside production" do
    assert_not Sentry.initialized?
  end
end
