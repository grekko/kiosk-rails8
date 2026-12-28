class Client < ApplicationRecord
  has_many :settlements, -> { newest_first }
  has_many :payments, -> { newest_first }

  scope :active, -> { where(suspended_at: nil) }
  scope :with_email, -> { where.not(email: nil) }

  normalizes :email, with: ->(email) { email.strip.presence }

  before_create :set_access_uuid

  validates :name, presence: true
  validates :email, uniqueness: true, allow_blank: true

  def suspended?
    suspended_at.present?
  end

  def suspend!
    update!(suspended_at: Time.current)
  end

  def reinstate!
    update!(suspended_at: nil)
  end

  def outstanding_payment_sum_in_cents = settlements_sum_in_cents(:completed)
  def paid_sum_in_cents = settlements_sum_in_cents(:paid)

  private

  # Uses the records when `settlements` and their positions are preloaded (Clients index), so a list
  # costs no query per Client; otherwise asks the database and leaves the association unloaded.
  def settlements_sum_in_cents(state)
    scope = settlements.loaded? ? settlements.select { it.aasm_state == state.to_s } : settlements.includes(:positions).where(aasm_state: state)
    scope.sum(&:price_in_cents)
  end

  def set_access_uuid
    self.access_uuid = SecureRandom.uuid
  end
end
