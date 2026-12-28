class Api::OrderPositionSerializer
  def self.call(position)
    {
      id: position.id,
      order_id: position.order_id,
      drink_id: position.drink_id,
      drink_name: position.drink.name,
      amount: position.amount,
      price_in_cents: position.price_in_cents,
      deposit_in_cents: position.deposit_in_cents,
      total_price_in_cents: position.total_price_in_cents
    }
  end
end
