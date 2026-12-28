class Drink < ApplicationRecord
  validates :name, presence: true
  validates :price_in_cents, presence: true, numericality: { only_integer: true }

  has_many :settlement_prices

  def price_in_cents_at(date:)
    settlement_price(date:)&.price_in_cents || price_in_cents
  end

  # Uses the records when `settlement_prices` is preloaded (Client Page), so a list costs no query per
  # position; same rule as the query: active, valid from `date` or earlier, latest valid_from first.
  def settlement_price(date:)
    return settlement_prices.active.order(valid_from: :desc).find_by(valid_from: Range.new(nil, date)) unless settlement_prices.loaded?

    settlement_prices.select { it.deactivated_at.nil? && it.valid_from <= date }.max_by(&:valid_from)
  end

  def current_price_in_cents = price_in_cents_at(date: Date.today)
  def current_settlement_price = settlement_price(date: Date.today)
end
