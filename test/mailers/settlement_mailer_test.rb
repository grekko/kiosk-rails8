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
    html = mail.html_part.body.decoded
    text = mail.text_part.body.decoded

    assert_includes html, "Januar 2026"
    assert_includes text, "Januar 2026"

    link = Nokogiri::HTML(html).at_css("a[href*='/external/settlement_tracking/']")
    assert link, "HTML part has no clickable tracking link"
    assert_includes text, link["href"]

    # open the link the way a client would
    client_page = Rails.application.routes.url_helpers.external_client_path(@client.access_uuid)
    browser = ActionDispatch::Integration::Session.new(Rails.application)
    browser.get URI(link["href"]).request_uri
    assert_equal 302, browser.response.status
    browser.follow_redirect!
    assert_equal 200, browser.response.status
    assert_equal client_page, browser.request.path
  end

  test "opened_notification goes to the kiosk with the report title and client name in the subject" do
    mail = SettlementMailer.with(settlement: @settlement).opened_notification

    assert_equal [ "kiosk@grekko.de" ], mail.to
    assert_includes mail.subject, "Januar 2026"
    assert_includes mail.subject, @client.name
    assert_equal "outbound", mail.message_stream
  end
end
