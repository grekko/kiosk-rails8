require "test_helper"

class PaymentsControllerTest < ActionDispatch::IntegrationTest
  include QueryCountHelpers

  setup { sign_in_as users(:one) }

  test "index lists the newest payment first with its client, amount and date" do
    older = Payment.create!(client: Client.create!(name: "Older-#{SecureRandom.hex(4)}"), amount_in_cents: 1000)
    newer = Payment.create!(client: Client.create!(name: "Newer-#{SecureRandom.hex(4)}"), amount_in_cents: 2550)

    get payments_path

    assert_response :success
    assert_select "#payments tbody tr", count: 2
    assert_select "#payments tbody tr:first-child td:first-child", text: newer.client.name
    assert_select "#payments tbody tr:first-child td.amount", text: "25,50 EUR"
    assert_select "#payments tbody tr:first-child td", text: newer.created_at.to_date.iso8601
    assert_select "#payments tbody tr:last-child td:first-child", text: older.client.name
  end

  test "index runs the same number of queries for more payments from different clients" do
    Payment.create!(client: Client.create!(name: "Payer-#{SecureRandom.hex(4)}"), amount_in_cents: 1000)
    few = count_queries { get payments_path }

    3.times { Payment.create!(client: Client.create!(name: "Payer-#{SecureRandom.hex(4)}"), amount_in_cents: 1000) }
    many = count_queries { get payments_path }

    assert_response :success
    assert_equal few, many
  end

  test "new renders the form prefilled with the outstanding amount" do
    client = Client.create!(name: "Payer-#{SecureRandom.hex(4)}")
    completed_settlement(client, 1000)

    get new_client_payment_path(client)

    assert_response :success
    assert_select "input[name=?][value=?]", "payment[amount_in_cents]", "1000"
  end

  test "create with a partial amount pays only the covered settlement" do
    client = Client.create!(name: "Payer-#{SecureRandom.hex(4)}")
    report = MonthlyReport.create!(title: "Report")
    oldest = completed_settlement(client, 1000, report:, generated_at: 2.days.ago)
    newest = completed_settlement(client, 1000, report:, generated_at: 1.day.ago)

    post client_payments_path(client), params: { payment: { amount_in_cents: 1000 } }

    assert_redirected_to clients_path
    assert oldest.reload.paid?
    assert newest.reload.completed?
    assert_equal 1000, client.payments.sole.amount_in_cents
  end

  test "create with an amount too low to cover anything redirects back with an alert" do
    client = Client.create!(name: "Payer-#{SecureRandom.hex(4)}")
    completed_settlement(client, 1000)

    post client_payments_path(client), params: { payment: { amount_in_cents: 500 } }

    assert_response :unprocessable_entity
    assert_equal 0, client.payments.count
    assert_select "p.flash.flash--alert", text: /Payment too low/
  end

  private

  def completed_settlement(client, price_in_cents, report: MonthlyReport.create!(title: "Report"), generated_at: Time.current)
    settlement = Settlement.create!(client:, monthly_report: report, generated_at:)
    drink = Drink.create!(name: "Beer-#{SecureRandom.hex(4)}", price_in_cents:)
    SettlementPosition.create!(settlement:, drink:, amount: 1, price_in_cents:)
    settlement.complete!
    settlement
  end
end
