class Api::DrinkInventoryRowSerializer
  def self.call(row)
    {
      id: row.id,
      name: row.name,
      ordered_count: row.ordered_count,
      settled_count: row.settled_count,
      remaining_count: row.remaining_count,
      purchase_price_in_cents: row.purchase_price,
      selling_price_in_cents: row.selling_price
    }
  end
end
