class Api::V1::DrinksController < Api::InternalController
  def index
    drinks = Drink.includes(:settlement_prices).order(:name)

    render json: { drinks: drinks.map { |drink| Api::DrinkSerializer.call(drink) } }
  end

  def create
    render_drink(Drink.create!(drink_params), status: :created)
  end

  def update
    drink = Drink.find(params.expect(:id))
    drink.update!(drink_params)

    render_drink(drink)
  end

  private

  def render_drink(drink, status: :ok)
    render json: { drink: Api::DrinkSerializer.call(drink) }, status: status
  end

  def drink_params
    params.expect(drink: [ :name, :price_in_cents ])
  end
end
