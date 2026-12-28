class InventoryController < ApplicationController
  def show
    @drink_inventory_rows = DrinkInventory.all_rows
    @ordered_in_cents = DrinkInventory.ordered_in_cents
    @settled_in_cents = DrinkInventory.settled_in_cents
    @unsettled_in_cents = DrinkInventory.unsettled_in_cents
  end
end
