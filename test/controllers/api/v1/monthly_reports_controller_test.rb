require "test_helper"

class Api::V1::MonthlyReportsControllerTest < ActionDispatch::IntegrationTest
  include ApiHelpers

  setup do
    @draft = MonthlyReport.create!(title: "January")
    @completed = MonthlyReport.create!(title: "February", completed_at: Time.current)
  end

  test "index lists drafts and completed reports with their state" do
    get api_v1_monthly_reports_path, headers: api_headers

    assert_response :success
    reports = response.parsed_body["monthly_reports"].index_by { |entry| entry["id"] }
    assert_equal "draft", reports.fetch(@draft.id)["state"]
    assert_nil reports.fetch(@draft.id)["completed_at"]
    assert_equal "completed", reports.fetch(@completed.id)["state"]
    assert_equal @completed.completed_at.iso8601, reports.fetch(@completed.id)["completed_at"]
  end

  test "index exposes the attached image, nil when there is none" do
    @draft.image.attach(io: StringIO.new("png-bytes"), filename: "january.png", content_type: "image/png")

    get api_v1_monthly_reports_path, headers: api_headers

    assert_response :success
    reports = response.parsed_body["monthly_reports"].index_by { |entry| entry["id"] }
    assert_equal "january.png", reports.fetch(@draft.id)["image_filename"]
    assert_match %r{\Ahttps?://}, reports.fetch(@draft.id)["image_url"]
    assert_nil reports.fetch(@completed.id)["image_url"]
    assert_nil reports.fetch(@completed.id)["image_filename"]
  end

  test "index filters by state" do
    get api_v1_monthly_reports_path(state: "draft"), headers: api_headers

    assert_response :success
    ids = response.parsed_body["monthly_reports"].map { |entry| entry["id"] }
    assert_includes ids, @draft.id
    assert_not_includes ids, @completed.id

    get api_v1_monthly_reports_path(state: "completed"), headers: api_headers

    assert_response :success
    ids = response.parsed_body["monthly_reports"].map { |entry| entry["id"] }
    assert_includes ids, @completed.id
    assert_not_includes ids, @draft.id
  end

  test "index returns nothing for an unknown state" do
    get api_v1_monthly_reports_path(state: "nonsense"), headers: api_headers

    assert_response :success
    assert_empty response.parsed_body["monthly_reports"]
  end

  test "complete marks the report as completed" do
    post complete_api_v1_monthly_report_path(@draft), headers: api_headers

    assert_response :success
    assert_equal "completed", response.parsed_body["monthly_report"]["state"]
    assert_not_nil response.parsed_body["monthly_report"]["completed_at"]
    assert @draft.reload.completed?
  end

  test "reopen moves the report back to draft" do
    post reopen_api_v1_monthly_report_path(@completed), headers: api_headers

    assert_response :success
    assert_equal "draft", response.parsed_body["monthly_report"]["state"]
    assert_nil response.parsed_body["monthly_report"]["completed_at"]
    assert_not @completed.reload.completed?
  end

  test "completing an unknown report returns not found" do
    post complete_api_v1_monthly_report_path(id: 0), headers: api_headers

    assert_response :not_found
    assert_equal "not_found", response.parsed_body["error"]
  end

  test "complete requires the api token" do
    post complete_api_v1_monthly_report_path(@draft)

    assert_response :unauthorized
    assert_not @draft.reload.completed?
  end

  # The CLI sends no usable type and a name without an extension, so the type must come from the content.
  test "create and update take flat multipart fields, and the file's type is read from its content" do
    post api_v1_monthly_reports_path, params: { title: "March", description: "…", image: upload("%PDF-1.4 made up") }, headers: api_headers
    assert_response :created
    report = MonthlyReport.find(response.parsed_body["monthly_report"]["id"])
    assert_equal "March", report.title
    assert_equal "application/pdf", response.parsed_body["monthly_report"]["image_content_type"]

    patch api_v1_monthly_report_path(report), params: { image: upload("\x89PNG\r\n\x1A\n made up".b) }, headers: api_headers
    assert_response :success
    assert_equal [ "March", "image/png" ], response.parsed_body["monthly_report"].values_at("title", "image_content_type")
  end

  test "create without any of its fields creates no report" do
    assert_no_difference -> { MonthlyReport.count } do
      [ {}, { title: "" }, { monthly_report: { title: "March" } } ].each do |params|
        post api_v1_monthly_reports_path, params:, headers: api_headers, as: :json
        assert_response :bad_request, params.inspect
        assert_equal "parameter_missing", response.parsed_body["error"]
      end
    end
  end

  test "an image that is no file, or no field at all, leaves the report as it is" do
    @draft.image.attach(io: StringIO.new("%PDF-1.4"), filename: "january.pdf")

    [ {}, { image: "" }, { image: "no-blob-id" } ].each do |params|
      patch api_v1_monthly_report_path(@draft), params:, headers: api_headers, as: :json
      assert_response :success, params.inspect
    end
    assert MonthlyReport.find(@draft.id).image.attached?
  end

  test "image answers the file, and a 404 when there is none" do
    @draft.image.attach(io: StringIO.new("%PDF-1.4 made up"), filename: "january.pdf")

    get image_api_v1_monthly_report_path(@draft), headers: api_headers
    assert_response :success
    assert_equal "application/octet-stream", response.media_type
    assert_equal "%PDF-1.4 made up", response.body

    get image_api_v1_monthly_report_path(@completed), headers: api_headers
    assert_response :not_found
    assert_equal "not_found", response.parsed_body["error"]
  end

  test "complete_settlements completes the drafts and answers their ids" do
    drafts = [ settlement, settlement ]
    done = settlement.tap(&:complete!)

    post complete_settlements_api_v1_monthly_report_path(@draft), headers: api_headers

    assert_response :success
    assert_equal drafts.map(&:id).sort, response.parsed_body["completed_settlement_ids"].sort
    assert (drafts + [ done ]).all? { it.reload.completed? }
  end

  test "schedule_settlement_emails mails each completed settlement once and leaves drafts alone" do
    completed = settlement.tap(&:complete!)
    draft = settlement

    assert_enqueued_emails 1 do
      2.times { post schedule_settlement_emails_api_v1_monthly_report_path(@draft), headers: api_headers }
    end

    assert_equal 0, response.parsed_body["scheduled_emails"]
    assert_not_nil completed.reload.email_sent_at
    assert_nil draft.reload.email_sent_at
  end

  test "index exposes the overall amount" do
    settlement.positions.create!(drink: Drink.create!(name: "Pils", price_in_cents: 120), amount: 3)

    get api_v1_monthly_reports_path, headers: api_headers

    assert_equal 3, response.parsed_body["monthly_reports"].find { it["id"] == @draft.id }["overall_amount"]
  end

  private

  def settlement
    client = Client.create!(name: "Alice", email: "alice-#{SecureRandom.hex(4)}@example.com")
    Settlement.create!(client:, monthly_report: @draft, generated_at: Date.current)
  end

  def upload(content)
    Rack::Test::UploadedFile.new(StringIO.new(content), "application/octet-stream", original_filename: "report")
  end
end
