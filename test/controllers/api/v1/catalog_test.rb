require "test_helper"

class Api::V1::CatalogTest < ActionDispatch::IntegrationTest
  include ApiHelpers

  test "drinks index exposes the price used for settlement positions" do
    drink = Drink.create!(name: "Pils-#{SecureRandom.hex(4)}", price_in_cents: 120)
    drink.settlement_prices.create!(price_in_cents: 150, valid_from: 1.day.ago)

    get api_v1_drinks_path, headers: api_headers

    assert_response :success
    payload = response.parsed_body["drinks"].find { |entry| entry["id"] == drink.id }
    assert_equal 120, payload["price_in_cents"]
    assert_equal 150, payload["current_settlement_price_in_cents"]
    assert_equal true, payload["has_current_settlement_price"]
  end

  test "drinks can be created and updated, but not without a name" do
    post api_v1_drinks_path, params: { drink: { name: "Pils", price_in_cents: 120 } }, headers: api_headers, as: :json
    assert_response :created
    drink = Drink.find(response.parsed_body["drink"]["id"])
    assert_equal false, response.parsed_body["drink"]["has_current_settlement_price"]

    patch api_v1_drink_path(drink), params: { drink: { price_in_cents: 130 } }, headers: api_headers, as: :json
    assert_response :success
    assert_equal 130, drink.reload.price_in_cents

    patch api_v1_drink_path(drink), params: { drink: { name: "" } }, headers: api_headers, as: :json
    assert_response :unprocessable_entity
  end

  test "settlement prices can be created, updated, listed and deactivated" do
    drink = Drink.create!(name: "Pils", price_in_cents: 120)
    post api_v1_settlement_prices_path, params: { settlement_price: { drink_id: drink.id, price_in_cents: 150, valid_from: "2026-01-01" } },
                                        headers: api_headers, as: :json
    assert_response :created
    price = SettlementPrice.find(response.parsed_body["settlement_price"]["id"])
    assert_equal "2026-01-01", response.parsed_body["settlement_price"]["valid_from"]

    patch api_v1_settlement_price_path(price), params: { settlement_price: { price_in_cents: 160 } }, headers: api_headers, as: :json
    assert_response :success

    get api_v1_settlement_prices_path, headers: api_headers
    assert_equal [ [ price.id, "Pils", 160 ] ], response.parsed_body["settlement_prices"].map { it.values_at("id", "drink_name", "price_in_cents") }

    post deactivate_api_v1_settlement_price_path(price), headers: api_headers
    assert_response :success
    assert_not_nil response.parsed_body["settlement_price"]["deactivated_at"]

    get api_v1_settlement_prices_path, headers: api_headers
    assert_empty response.parsed_body["settlement_prices"]

    post api_v1_settlement_prices_path, params: { settlement_price: { drink_id: 0 } }, headers: api_headers, as: :json
    assert_response :unprocessable_entity
  end

  test "inventory answers the stock and the three sums" do
    drink = Drink.create!(name: "Pils", price_in_cents: 120)
    Order.create!(ordered_at: Date.current).positions.create!(drink:, amount: 20, price_in_cents: 2000)
    client = Client.create!(name: "Alice")
    report = MonthlyReport.create!(title: "January")
    completed, paid, _draft = [ 3, 2, 1 ].map do |amount|
      Settlement.create!(client:, monthly_report: report, generated_at: Date.current).tap { it.positions.create!(drink:, amount:) }
    end
    [ completed, paid ].each(&:complete!)
    paid.mark_paid!

    get api_v1_inventory_path, headers: api_headers

    assert_response :success
    inventory = response.parsed_body["inventory"]
    assert_equal({ "id" => drink.id, "name" => "Pils", "ordered_count" => 20, "settled_count" => 6, "remaining_count" => 14,
                   "purchase_price_in_cents" => 1680, "selling_price_in_cents" => 1680 }, inventory["drinks"].sole)
    assert_equal [ 2000, 240, 360 ], inventory.values_at("ordered_in_cents", "settled_in_cents", "unsettled_in_cents")
  end

  test "monthly reports index lists the newest report first" do
    older = MonthlyReport.create!(title: "January")
    newer = MonthlyReport.create!(title: "February")

    get api_v1_monthly_reports_path, headers: api_headers

    assert_response :success
    ids = response.parsed_body["monthly_reports"].map { |entry| entry["id"] }
    assert_equal [ newer.id, older.id ], ids & [ newer.id, older.id ]
  end
end
