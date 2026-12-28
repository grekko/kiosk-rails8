class Api::V1::InventoryController < Api::InternalController
  def show
    render json: {
      inventory: {
        drinks: DrinkInventory.all_rows.map { |row| Api::DrinkInventoryRowSerializer.call(row) },
        ordered_in_cents: DrinkInventory.ordered_in_cents,
        settled_in_cents: DrinkInventory.settled_in_cents,
        unsettled_in_cents: DrinkInventory.unsettled_in_cents
      }
    }
  end
end
