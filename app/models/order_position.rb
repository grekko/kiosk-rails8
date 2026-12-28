class OrderPosition < ApplicationRecord
  belongs_to :order
  belongs_to :drink

  validates :amount, presence: true, numericality: { only_integer: true }
  validates :price_in_cents, presence: true, numericality: { only_integer: true }
  validates :deposit_in_cents, presence: true, numericality: { only_integer: true }
end
