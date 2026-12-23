class Api::V1::DrinksController < Api::InternalController
  def index
    drinks = Drink.includes(:settlement_prices).order(:name)

    render json: { drinks: drinks.map { |drink| Api::DrinkSerializer.call(drink) } }
  end
end
