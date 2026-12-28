require "test_helper"

class SettlementPricesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "index lists active prices only" do
    active = create_price(price_in_cents: 120)
    inactive = create_price(price_in_cents: 130)
    inactive.deactivate

    get settlement_prices_path

    assert_response :success
    assert_select "#settlements", text: /#{active.drink.name}/
    assert_select "#settlements", text: /#{inactive.drink.name}/, count: 0
  end

  test "new renders the form" do
    get new_settlement_price_path

    assert_response :success
  end

  test "edit renders the form" do
    price = create_price

    get edit_settlement_price_path(price)

    assert_response :success
  end

  test "create saves the price and redirects to the list" do
    drink = Drink.create!(name: "Pils-#{SecureRandom.hex(4)}", price_in_cents: 150)

    assert_difference -> { SettlementPrice.count }, 1 do
      post settlement_prices_path, params: { settlement_price: { drink_id: drink.id, price_in_cents: 120, valid_from: "2026-01-01" } }
    end

    assert_redirected_to settlement_prices_path
    price = drink.settlement_prices.sole
    assert_equal 120, price.price_in_cents
    assert_equal Date.new(2026, 1, 1), price.valid_from.to_date
  end

  test "create without a price does not save" do
    drink = Drink.create!(name: "Pils-#{SecureRandom.hex(4)}", price_in_cents: 150)

    assert_no_difference -> { SettlementPrice.count } do
      post settlement_prices_path, params: { settlement_price: { drink_id: drink.id, price_in_cents: "", valid_from: "2026-01-01" } }
    end

    assert_response :unprocessable_entity
  end

  test "update changes the price" do
    price = create_price(price_in_cents: 120)

    patch settlement_price_path(price), params: { settlement_price: { price_in_cents: 140 } }

    assert_redirected_to settlement_prices_path
    assert_equal 140, price.reload.price_in_cents
  end

  test "update without a price does not save" do
    price = create_price(price_in_cents: 120)

    patch settlement_price_path(price), params: { settlement_price: { price_in_cents: "" } }

    assert_response :unprocessable_entity
    assert_equal 120, price.reload.price_in_cents
  end

  test "deactivate sets deactivated_at" do
    price = create_price

    patch deactivate_settlement_price_path(price)

    assert_redirected_to settlement_prices_path
    assert_not_nil price.reload.deactivated_at
  end

  test "edit preselects the price's own drink and offers no other drink with an active price" do
    free, taken, own = %w[Free Taken Own].map { Drink.create!(name: it, price_in_cents: 100) }
    SettlementPrice.create!(drink: taken, price_in_cents: 150, valid_from: "2026-01-01")
    # Two active prices of one drink: the other one must not hide it either
    price = 2.times.map { SettlementPrice.create!(drink: own, price_in_cents: 150, valid_from: "2026-01-01") }.last

    get edit_settlement_price_path(price)

    assert_select "select#settlement_price_drink_id option", count: 2
    assert_select "select#settlement_price_drink_id option[value='#{free.id}']"
    assert_select "select#settlement_price_drink_id option[selected]", text: "Own", count: 1

    get new_settlement_price_path

    assert_select "select#settlement_price_drink_id option", text: "Free", count: 1
    assert_select "select#settlement_price_drink_id option", count: 1
  end

  private

  def create_price(price_in_cents: 120)
    drink = Drink.create!(name: "Pils-#{SecureRandom.hex(4)}", price_in_cents: 150)
    SettlementPrice.create!(drink:, price_in_cents:, valid_from: Date.new(2026, 1, 1))
  end
end
