class Api::V1::OrdersController < Api::InternalController
  def index
    orders = Order.with_attached_invoice.includes(positions: :drink).order(ordered_at: :desc)

    render json: { orders: orders.map { |order| Api::OrderSerializer.call(order) } }
  end

  def create
    render_order(Order.create!(order_params), status: :created)
  end

  def update
    order = Order.find(params.expect(:id))
    order.update!(require_change(order_params, "ordered_at or invoice"))

    render_order(order)
  end

  def invoice = send_attachment(Order.find(params.expect(:id)).invoice)

  private

  def render_order(order, status: :ok)
    render json: { order: Api::OrderSerializer.call(order) }, status: status
  end

  # Flat, not under "order": bin/kiosk-api sends an upload as multipart fields
  def order_params = upload_params(:ordered_at, file: :invoice)
end
