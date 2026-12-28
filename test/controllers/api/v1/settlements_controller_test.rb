require "test_helper"

class Api::V1::SettlementsControllerTest < ActionDispatch::IntegrationTest
  include ApiHelpers
  include QueryCountHelpers
  include SolidQueueHelpers

  setup do
    @client = Client.create!(name: "Alice-#{SecureRandom.hex(4)}", email: "alice-#{SecureRandom.hex(4)}@example.com")
    @report = MonthlyReport.create!(title: "January")
    @drink = Drink.create!(name: "Pils-#{SecureRandom.hex(4)}", price_in_cents: 120)
  end

  test "create returns the settlement including its positions" do
    post api_v1_settlements_path,
         params: {
           settlement: {
             client_id: @client.id,
             monthly_report_id: @report.id,
             generated_at: "2026-01-31",
             positions: [ { drink_id: @drink.id, amount: 3 } ]
           }
         },
         headers: api_headers,
         as: :json

    assert_response :created
    settlement = response.parsed_body["settlement"]
    assert_equal "draft", settlement["state"]
    assert_equal @client.id, settlement["client_id"]
    assert_equal "2026-01-31", settlement["generated_at"]
    assert_equal 360, settlement["price_in_cents"]
    assert_equal [ 3 ], settlement["positions"].map { |position| position["amount"] }
  end

  test "create without positions works" do
    post api_v1_settlements_path,
         params: { settlement: { client_id: @client.id, monthly_report_id: @report.id, generated_at: "2026-01-31" } },
         headers: api_headers,
         as: :json

    assert_response :created
    assert_equal 0, response.parsed_body["settlement"]["price_in_cents"]
  end

  test "create with an unknown client returns a validation error" do
    post api_v1_settlements_path,
         params: { settlement: { client_id: 0, monthly_report_id: @report.id, generated_at: "2026-01-31" } },
         headers: api_headers,
         as: :json

    assert_response :unprocessable_entity
    assert_equal "validation_failed", response.parsed_body["error"]
    assert_includes response.parsed_body["details"].keys, "client"
  end

  test "create rolls back the settlement when a position is invalid" do
    assert_no_difference -> { Settlement.count } do
      post api_v1_settlements_path,
           params: {
             settlement: {
               client_id: @client.id,
               monthly_report_id: @report.id,
               generated_at: "2026-01-31",
               positions: [ { drink_id: 0, amount: 1 } ]
             }
           },
           headers: api_headers,
           as: :json
    end

    assert_response :unprocessable_entity
  end

  test "create without the settlement key returns a 400" do
    post api_v1_settlements_path, params: { client_id: @client.id }, headers: api_headers, as: :json

    assert_response :bad_request
    assert_equal "parameter_missing", response.parsed_body["error"]
  end

  test "update changes the settlement" do
    settlement = create_settlement

    patch api_v1_settlement_path(settlement), params: { settlement: { generated_at: "2026-02-28" } },
                                           headers: api_headers, as: :json

    assert_response :success
    assert_equal "2026-02-28", response.parsed_body["settlement"]["generated_at"]
    assert_equal Date.new(2026, 2, 28), settlement.reload.generated_at
  end

  test "update refuses to change a completed settlement" do
    settlement = create_settlement
    settlement.complete!

    patch api_v1_settlement_path(settlement), params: { settlement: { generated_at: "2026-02-28" } },
                                           headers: api_headers, as: :json

    assert_response :unprocessable_entity
    assert_equal "validation_failed", response.parsed_body["error"]
    assert_includes response.parsed_body["message"], Settlement::LOCKED_MESSAGE
    assert_not_equal Date.new(2026, 2, 28), settlement.reload.generated_at
  end

  test "show returns a single settlement and unknown ids return a 404" do
    settlement = create_settlement

    get api_v1_settlement_path(settlement), headers: api_headers
    assert_response :success
    assert_equal settlement.id, response.parsed_body["settlement"]["id"]

    get api_v1_settlement_path(id: 0), headers: api_headers

    assert_response :not_found
    assert_equal "not_found", response.parsed_body["error"]
  end

  test "index can be filtered by client and state" do
    settlement = create_settlement
    other = Settlement.create!(client: Client.create!(name: "Bob-#{SecureRandom.hex(4)}"),
                               monthly_report: @report, generated_at: Date.current)

    get api_v1_settlements_path(client_id: @client.id), headers: api_headers
    assert_response :success
    ids = response.parsed_body["settlements"].map { |entry| entry["id"] }
    assert_equal [ settlement.id ], ids

    get api_v1_settlements_path(state: "completed"), headers: api_headers

    assert_response :success
    ids = response.parsed_body["settlements"].map { |entry| entry["id"] }
    assert_not_includes ids, settlement.id
    assert_not_includes ids, other.id
  end

  test "complete transitions the settlement and refuses a second attempt" do
    settlement = create_settlement

    post complete_api_v1_settlement_path(settlement), headers: api_headers
    assert_response :success
    assert_equal "completed", response.parsed_body["settlement"]["state"]

    post complete_api_v1_settlement_path(settlement), headers: api_headers

    assert_response :unprocessable_entity
    assert_equal "invalid_transition", response.parsed_body["error"]
    assert settlement.reload.completed?
  end

  test "reopen moves a completed settlement back to draft" do
    settlement = create_settlement
    settlement.complete!

    post reopen_api_v1_settlement_path(settlement), headers: api_headers

    assert_response :success
    assert_equal "draft", response.parsed_body["settlement"]["state"]
    assert_nil response.parsed_body["settlement"]["completed_at"]
    assert settlement.reload.draft?
  end

  test "reopen refuses a paid settlement" do
    settlement = create_settlement
    settlement.complete!
    settlement.mark_paid!

    post reopen_api_v1_settlement_path(settlement), headers: api_headers

    assert_response :unprocessable_entity
    assert_equal "invalid_transition", response.parsed_body["error"]
    assert_equal "Event 'reopen' cannot transition from 'paid'.", response.parsed_body["message"]
    assert settlement.reload.paid?
  end

  test "reopen refuses an emailed settlement" do
    settlement = create_settlement
    settlement.complete!
    settlement.update!(email_sent_at: Time.current)

    post reopen_api_v1_settlement_path(settlement), headers: api_headers

    assert_response :unprocessable_entity
    assert_equal "invalid_transition", response.parsed_body["error"]
    assert_equal "Event 'reopen' cannot transition from 'completed'. Failed callback(s): [:email_not_sent?].",
                 response.parsed_body["message"]
    assert settlement.reload.completed?
  end

  test "send_email delivers the settlement mail once" do
    settlement = create_settlement
    settlement.complete!

    assert_enqueued_emails 1 do
      post send_email_api_v1_settlement_path(settlement), headers: api_headers
    end

    assert_response :success
    assert_not_nil response.parsed_body["settlement"]["email_sent_at"]
    assert_not_nil settlement.reload.email_sent_at

    assert_no_enqueued_emails do
      post send_email_api_v1_settlement_path(settlement), headers: api_headers
    end

    assert_response :unprocessable_entity
    assert_equal "validation_failed", response.parsed_body["error"]
  end

  test "send_email fails for a client without an email address" do
    client = Client.create!(name: "No Mail-#{SecureRandom.hex(4)}")
    settlement = Settlement.create!(client: client, monthly_report: @report, generated_at: Date.current)
    settlement.complete!

    assert_no_enqueued_emails do
      post send_email_api_v1_settlement_path(settlement), headers: api_headers
    end

    assert_response :unprocessable_entity
    assert_includes response.parsed_body["message"], "Client must have an email address"
  end

  test "send_email refuses a draft" do
    settlement = create_settlement

    assert_no_enqueued_emails do
      post send_email_api_v1_settlement_path(settlement), headers: api_headers
    end

    assert_response :unprocessable_entity
    assert_equal "validation_failed", response.parsed_body["error"]
    assert_includes response.parsed_body["message"], "Only a completed or paid settlement can be emailed"
    assert_nil settlement.reload.email_sent_at
  end

  test "a draft is answered with its stored price, not one computed from today's drink price" do
    settlement = create_settlement
    settlement.positions.create!(drink: @drink, amount: 1)
    @drink.update!(price_in_cents: 999)

    get api_v1_settlement_path(settlement), headers: api_headers

    payload = response.parsed_body["settlement"]
    assert_equal 120, payload["price_in_cents"]
    assert_equal [ false, false ], payload.values_at("emailable", "reopenable")
  end

  test "index runs the same number of queries for more completed settlements" do
    add = -> { create_settlement.tap { it.positions.create!(drink: @drink, amount: 1) }.complete! }
    add.call
    few = count_queries { get api_v1_settlements_path, headers: api_headers }
    3.times { add.call }

    assert_equal few, count_queries { get api_v1_settlements_path, headers: api_headers }
    assert_equal [ [ true, true ] ], response.parsed_body["settlements"].map { it.values_at("emailable", "reopenable") }.uniq
  end

  test "destroy deletes a draft with its positions and refuses every other settlement" do
    settlement = create_settlement
    settlement.positions.create!(drink: @drink, amount: 1)
    delete api_v1_settlement_path(settlement), headers: api_headers
    assert_response :no_content
    assert_not Settlement.exists?(settlement.id)
    assert_empty SettlementPosition.where(settlement_id: settlement.id)

    completed = create_settlement.tap(&:complete!) # without positions, which would refuse by themselves
    delete api_v1_settlement_path(completed), headers: api_headers
    assert_response :unprocessable_entity
    assert_equal "Only a draft settlement can be deleted", response.parsed_body["message"]
    assert Settlement.exists?(completed.id)
  end

  test "a failed mail is shown and can be retried once" do
    load_solid_queue_tables
    settlement = create_settlement.tap(&:complete!)
    fail_settlement_email(settlement)

    get api_v1_settlements_path, headers: api_headers
    assert_equal({ "error" => "RuntimeError", "message" => "Postmark is down" }, response.parsed_body["settlements"].sole["failed_email"])

    post retry_email_api_v1_settlement_path(settlement), headers: api_headers
    assert_response :success
    assert_nil response.parsed_body["settlement"]["failed_email"]

    post retry_email_api_v1_settlement_path(settlement), headers: api_headers
    assert_response :unprocessable_entity
    assert_equal "no_failed_email", response.parsed_body["error"]
  end

  private

  def create_settlement
    Settlement.create!(client: @client, monthly_report: @report, generated_at: Date.current)
  end
end
