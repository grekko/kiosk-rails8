class Api::V1::OrderPositionsController < Api::InternalController
  def create
    order = Order.find(params.expect(:order_id))

    render_position(order.positions.create!(position_params), status: :created)
  end

  def update
    position = OrderPosition.find(params.expect(:id))
    position.update!(position_params)

    render_position(position)
  end

  private

  # The database computes total_price_in_cents, so read the saved row again
  def render_position(position, status: :ok)
    render json: { position: Api::OrderPositionSerializer.call(position.reload) }, status: status
  end

  def position_params
    params.expect(position: [ :drink_id, :amount, :price_in_cents, :deposit_in_cents ])
  end
end
