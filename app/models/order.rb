class Order < ApplicationRecord
  validates :ordered_at, presence: true

  has_one_attached :invoice
  has_many :positions, class_name: "OrderPosition", dependent: :destroy

  # Block sums use preloaded positions, so a list costs no query per Order.
  def price_in_cents
    positions.sum(&:price_in_cents)
  end

  def deposit_in_cents
    positions.sum(&:deposit_in_cents)
  end

  def total_price_in_cents
    price_in_cents + deposit_in_cents
  end
end
