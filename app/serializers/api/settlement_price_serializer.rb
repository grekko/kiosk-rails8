class Api::SettlementPriceSerializer
  def self.call(price)
    {
      id: price.id,
      drink_id: price.drink_id,
      drink_name: price.drink.name,
      price_in_cents: price.price_in_cents,
      valid_from: price.valid_from.iso8601,
      deactivated_at: price.deactivated_at&.iso8601
    }
  end
end
