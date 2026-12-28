require "test_helper"

class Api::V1::PaymentsControllerTest < ActionDispatch::IntegrationTest
  include ApiHelpers

  setup do
    @client = Client.create!(name: "Alice")
    @oldest, @newest = [ 2, 1 ].map { completed_settlement(it.days.ago) }
  end

  test "create pays what the amount covers, oldest first, and names it" do
    pay(1500)

    assert_response :created
    payment = response.parsed_body["payment"]
    assert_equal [ "Alice", 1000 ], payment.values_at("client_name", "amount_in_cents")
    assert_equal [ { "id" => @oldest.id, "monthly_report_title" => "January", "price_in_cents" => 1000 } ], payment["settlements"]
    assert @oldest.reload.paid?
    assert @newest.reload.completed?

    get api_v1_payments_path, headers: api_headers
    assert_equal [ payment ], response.parsed_body["payments"]
  end

  test "an explicit null pays everything" do
    pay(nil)

    assert_response :created
    assert_equal [ @oldest.id, @newest.id ].sort, response.parsed_body["payment"]["settlements"].map { it["id"] }.sort
  end

  test "a missing, misspelled, guessed or too low amount books nothing" do
    assert_no_difference -> { Payment.count } do
      [ {}, { payment: {} }, { payment: { amount: 1000 } } ].each do |params|
        post api_v1_client_payments_path(@client), params:, headers: api_headers, as: :json
        assert_response :bad_request, params.inspect
      end

      [ "1000", "1000,50", 1000.5, "" ].each do |amount|
        pay(amount)
        assert_response :unprocessable_entity
        assert_equal "invalid_amount", response.parsed_body["error"], amount.inspect
      end

      pay(999)
      assert_equal "payment_too_low", response.parsed_body["error"]
    end
  end

  private

  def pay(amount)
    post api_v1_client_payments_path(@client), params: { payment: { amount_in_cents: amount } }, headers: api_headers, as: :json
  end

  def completed_settlement(generated_at)
    settlement = Settlement.create!(client: @client, monthly_report: MonthlyReport.create!(title: "January"), generated_at:)
    settlement.positions.create!(drink: Drink.create!(name: "Beer", price_in_cents: 1000), amount: 1)
    settlement.tap(&:complete!)
  end
end
