class Api::V1::SettlementPricesController < Api::InternalController
  before_action :set_price, only: %i[ update deactivate ]

  def index
    prices = SettlementPrice.active.includes(:drink)

    render json: { settlement_prices: prices.map { |price| Api::SettlementPriceSerializer.call(price) } }
  end

  def create
    @price = SettlementPrice.create!(price_params)

    render_price(status: :created)
  end

  def update
    @price.update!(price_params)

    render_price
  end

  def deactivate
    return render_validation_errors(@price) unless @price.deactivate

    render_price
  end

  private

  def set_price
    @price = SettlementPrice.find(params.expect(:id))
  end

  def render_price(status: :ok)
    render json: { settlement_price: Api::SettlementPriceSerializer.call(@price) }, status: status
  end

  def price_params
    params.expect(settlement_price: [ :drink_id, :price_in_cents, :valid_from ])
  end
end
