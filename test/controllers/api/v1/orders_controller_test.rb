require "test_helper"

class Api::V1::OrdersControllerTest < ActionDispatch::IntegrationTest
  include ApiHelpers
  include QueryCountHelpers

  setup do
    @drink = Drink.create!(name: "Pils", price_in_cents: 120)
    @order = Order.create!(ordered_at: "2026-01-15")
  end

  test "index lists orders with their sums, positions and invoice name, at a constant number of queries" do
    @order.positions.create!(drink: @drink, amount: 20, price_in_cents: 2400, deposit_in_cents: 300)
    @order.invoice.attach(io: StringIO.new("%PDF-1.4"), filename: "januar.pdf")
    few = count_queries { get api_v1_orders_path, headers: api_headers }

    order = response.parsed_body["orders"].sole
    assert_equal [ "2026-01-15", 2400, 300, 2700, "januar.pdf" ],
                 order.values_at("ordered_at", "price_in_cents", "deposit_in_cents", "total_price_in_cents", "invoice_filename")
    assert_equal [ "Pils", 20, 2700 ], order["positions"].sole.values_at("drink_name", "amount", "total_price_in_cents")

    3.times { Order.create!(ordered_at: "2026-01-16").positions.create!(drink: @drink, amount: 1) }
    assert_equal few, count_queries { get api_v1_orders_path, headers: api_headers }
  end

  test "create and update take flat multipart fields" do
    invoice = Rack::Test::UploadedFile.new(StringIO.new("%PDF-1.4"), "application/octet-stream", original_filename: "invoice.pdf")
    post api_v1_orders_path, params: { ordered_at: "2026-02-01", invoice: }, headers: api_headers
    assert_response :created
    order = Order.find(response.parsed_body["order"]["id"])
    assert_equal "application/pdf", order.invoice.content_type

    patch api_v1_order_path(order), params: { ordered_at: "2026-02-02" }, headers: api_headers
    assert_response :success
    assert_equal [ "2026-02-02", "invoice.pdf" ], response.parsed_body["order"].values_at("ordered_at", "invoice_filename")

    post api_v1_orders_path, headers: api_headers
    assert_response :unprocessable_entity
  end

  test "an update that names no field is refused and leaves the order as it is" do
    @order.invoice.attach(io: StringIO.new("%PDF-1.4"), filename: "januar.pdf")

    patch api_v1_order_path(@order), params: {}, headers: api_headers, as: :json

    assert_response :bad_request
    assert_equal "parameter_missing", response.parsed_body["error"]
    assert_includes response.parsed_body["message"], "ordered_at or invoice"
    assert @order.reload.invoice.attached?
  end

  test "an invoice that is no file or has no content refuses the whole update" do
    @order.invoice.attach(io: StringIO.new("%PDF-1.4"), filename: "januar.pdf")
    empty = Rack::Test::UploadedFile.new(StringIO.new(""), "application/octet-stream", original_filename: "empty.pdf")

    [ { invoice: "" }, { invoice: "no-blob-id" }, { ordered_at: "2026-03-03", invoice: "" },
      { ordered_at: "2026-03-03", invoice: "no-blob-id" }, { ordered_at: "2026-03-03", invoice: empty } ].each do |params|
      patch api_v1_order_path(@order), params:, headers: api_headers
      assert_response :bad_request, params.inspect
      assert_equal "parameter_missing", response.parsed_body["error"]
      assert_includes response.parsed_body["message"], "invoice"
    end
    @order.reload
    assert_equal Date.new(2026, 1, 15), @order.ordered_at.to_date
    assert_equal "%PDF-1.4", @order.invoice.download
  end

  test "invoice answers the file, and a 404 when there is none" do
    get invoice_api_v1_order_path(@order), headers: api_headers
    assert_response :not_found
    assert_equal "not_found", response.parsed_body["error"]

    @order.invoice.attach(io: StringIO.new("%PDF-1.4 made up"), filename: "januar.pdf")

    get invoice_api_v1_order_path(@order), headers: api_headers
    assert_response :success
    assert_equal "application/octet-stream", response.media_type
    assert_equal "%PDF-1.4 made up", response.body
  end

  test "a position is added and updated, each time with its new total" do
    post api_v1_order_positions_path(@order), params: { position: { drink_id: @drink.id, amount: 20, price_in_cents: 2400, deposit_in_cents: 300 } },
                                              headers: api_headers, as: :json
    assert_response :created
    assert_equal 2700, response.parsed_body["position"]["total_price_in_cents"]

    patch api_v1_order_position_path(response.parsed_body["position"]["id"]), params: { position: { price_in_cents: 1200 } },
                                                                              headers: api_headers, as: :json
    assert_response :success
    assert_equal 1500, response.parsed_body["position"]["total_price_in_cents"]
    assert_equal 1500, @order.reload.total_price_in_cents

    patch api_v1_order_position_path(0), params: { position: { amount: 1 } }, headers: api_headers, as: :json
    assert_response :not_found
  end
end
