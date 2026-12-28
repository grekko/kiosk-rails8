require "test_helper"

class Api::V1::SettlementPositionsControllerTest < ActionDispatch::IntegrationTest
  include ApiHelpers

  setup do
    @client = Client.create!(name: "Alice-#{SecureRandom.hex(4)}")
    @report = MonthlyReport.create!(title: "January")
    @drink = Drink.create!(name: "Pils-#{SecureRandom.hex(4)}", price_in_cents: 120)
    @settlement = Settlement.create!(client: @client, monthly_report: @report, generated_at: Date.current)
    3.times { @settlement.positions.create!(drink: @drink, amount: 1).destroy! } # a position's id is never the settlement's
  end

  test "create prices the position from the drink price" do
    post api_v1_settlement_positions_path(@settlement),
         params: { position: { drink_id: @drink.id, amount: 2 } },
         headers: api_headers, as: :json

    assert_response :created
    position = response.parsed_body["position"]
    assert_equal 240, position["price_in_cents"]
    assert_equal @drink.name, position["drink_name"]
    assert_equal 240, @settlement.reload.price_in_cents
  end

  test "update changes the amount" do
    position = @settlement.positions.create!(drink: @drink, amount: 1)

    patch api_v1_settlement_position_path(position),
          params: { position: { amount: 5 } },
          headers: api_headers, as: :json

    assert_response :success
    assert_equal 5, position.reload.amount
    assert_equal 600, position.price_in_cents
    assert_equal 600, @settlement.reload.price_in_cents
  end

  test "destroy removes the position" do
    position = @settlement.positions.create!(drink: @drink, amount: 1)

    delete api_v1_settlement_position_path(position), headers: api_headers

    assert_response :no_content
    assert_equal 0, @settlement.positions.count
  end

  test "an unknown position or settlement is not found" do
    patch api_v1_settlement_position_path(0), params: { position: { amount: 5 } }, headers: api_headers, as: :json
    assert_response :not_found

    post api_v1_settlement_positions_path(0), params: { position: { drink_id: @drink.id, amount: 1 } }, headers: api_headers, as: :json
    assert_response :not_found
  end

  test "create, update and destroy are refused on a completed settlement" do
    position = @settlement.positions.create!(drink: @drink, amount: 1)
    @settlement.complete!

    post api_v1_settlement_positions_path(@settlement), params: { position: { drink_id: @drink.id, amount: 2 } },
                                                    headers: api_headers, as: :json
    assert_refused

    patch api_v1_settlement_position_path(position), params: { position: { amount: 5 } },
                                                               headers: api_headers, as: :json
    assert_refused

    delete api_v1_settlement_position_path(position), headers: api_headers
    assert_refused

    assert_equal [ 1 ], @settlement.positions.reload.map(&:amount)
  end

  private

  def assert_refused
    assert_response :unprocessable_entity
    assert_equal "validation_failed", response.parsed_body["error"]
    assert_equal SettlementPosition::LOCKED_MESSAGE, response.parsed_body["message"]
  end
end
