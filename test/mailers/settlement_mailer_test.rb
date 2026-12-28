require "test_helper"

class SettlementMailerTest < ActionMailer::TestCase
  setup do
    @client = Client.create!(name: "Alice-#{SecureRandom.hex(4)}", email: "alice@example.com")
    @report = MonthlyReport.create!(title: "Januar 2026")
    @settlement = Settlement.create!(client: @client, monthly_report: @report, generated_at: Date.current)
  end

  test "completed_mail goes to the client with the report title in the subject" do
    mail = SettlementMailer.with(settlement: @settlement).completed_mail

    assert_equal [ "alice@example.com" ], mail.to
    assert_includes mail.subject, "Januar 2026"
    assert_equal "outbound", mail.message_stream
  end

  test "completed_mail holds the tracking link in both parts, and the link reaches the client page" do
    mail = SettlementMailer.with(settlement: @settlement).completed_mail
    url_pattern = %r{https?://\S+/external/settlement_tracking/[^")\s]+}

    assert_includes mail.html_part.body.decoded, "Januar 2026"
    assert_includes mail.text_part.body.decoded, "Januar 2026"
    assert_match url_pattern, mail.html_part.body.decoded
    assert_match url_pattern, mail.text_part.body.decoded

    html_url = mail.html_part.body.decoded[url_pattern]
    assert_equal html_url, mail.text_part.body.decoded[url_pattern]

    # open the link the way a client would
    integration = ActionDispatch::Integration::Session.new(Rails.application)
    integration.get URI(html_url).request_uri
    assert_equal Rails.application.routes.url_helpers.external_client_path(@client.access_uuid), URI(integration.response.location).path
  end

  test "opened_notification goes to the kiosk with the report title and client name in the subject" do
    mail = SettlementMailer.with(settlement: @settlement).opened_notification

    assert_equal [ "kiosk@grekko.de" ], mail.to
    assert_includes mail.subject, "Januar 2026"
    assert_includes mail.subject, @client.name
    assert_equal "outbound", mail.message_stream
  end
end
