class Api::OrderSerializer
  def self.call(order)
    {
      id: order.id,
      ordered_at: order.ordered_at.iso8601,
      price_in_cents: order.price_in_cents,
      deposit_in_cents: order.deposit_in_cents,
      total_price_in_cents: order.total_price_in_cents,
      invoice_filename: order.invoice.attached? ? order.invoice.filename.to_s : nil,
      positions: order.positions.map { |position| Api::OrderPositionSerializer.call(position) }
    }
  end
end
