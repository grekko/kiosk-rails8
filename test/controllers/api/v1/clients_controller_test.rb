require "test_helper"

class Api::V1::ClientsControllerTest < ActionDispatch::IntegrationTest
  include ApiHelpers
  include QueryCountHelpers

  test "index lists clients with their sums, but never the uuid that opens their page" do
    client = Client.create!(name: "Alice", email: "alice@example.com")
    settle(client, 300)
    settle(client, 200).mark_paid!

    get api_v1_clients_path, headers: api_headers

    assert_response :success
    payload = response.parsed_body["clients"].find { |entry| entry["id"] == client.id }
    assert_equal({ "id" => client.id, "name" => "Alice", "email" => "alice@example.com", "suspended" => false,
                   "outstanding_in_cents" => 300, "paid_in_cents" => 200 }, payload)
    assert_not_includes response.body, client.access_uuid
  end

  test "index can be scoped to active clients" do
    active = Client.create!(name: "Active")
    suspended = Client.create!(name: "Suspended", suspended_at: Time.current)

    get api_v1_clients_path(active: true), headers: api_headers

    assert_response :success
    ids = response.parsed_body["clients"].map { |entry| entry["id"] }
    assert_includes ids, active.id
    assert_not_includes ids, suspended.id
  end

  test "index runs the same number of queries for more clients" do
    settle(Client.create!(name: "One"), 100)
    few = count_queries { get api_v1_clients_path, headers: api_headers }
    3.times { settle(Client.create!(name: "More"), 100) }

    assert_equal few, count_queries { get api_v1_clients_path, headers: api_headers }
  end

  test "create and update save a client and refuse an invalid one" do
    post api_v1_clients_path, params: { client: { name: "Alice", email: "alice@example.com" } }, headers: api_headers, as: :json
    assert_response :created
    client = Client.find(response.parsed_body["client"]["id"])

    patch api_v1_client_path(client), params: { client: { email: nil } }, headers: api_headers, as: :json
    assert_response :success
    assert_nil client.reload.email

    patch api_v1_client_path(client), params: { client: { name: "" } }, headers: api_headers, as: :json
    assert_response :unprocessable_entity
    assert_equal "Alice", client.reload.name

    assert_no_difference -> { Client.count } do
      post api_v1_clients_path, params: { client: { name: "" } }, headers: api_headers, as: :json
    end
    assert_response :unprocessable_entity
  end

  test "suspend and reinstate take each other back" do
    client = Client.create!(name: "Alice")

    post suspend_api_v1_client_path(client), headers: api_headers
    assert_equal true, response.parsed_body["client"]["suspended"]
    assert client.reload.suspended?

    post reinstate_api_v1_client_path(client), headers: api_headers
    assert_equal false, response.parsed_body["client"]["suspended"]
    assert_not client.reload.suspended?
  end

  private

  def settle(client, price_in_cents)
    drink = Drink.create!(name: "Pils", price_in_cents:)
    Settlement.create!(client:, monthly_report: MonthlyReport.create!(title: "January"), generated_at: Date.current).tap do |settlement|
      settlement.positions.create!(drink:, amount: 1)
      settlement.complete!
    end
  end
end
