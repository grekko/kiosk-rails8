class Api::V1::PaymentsController < Api::InternalController
  def index
    payments = Payment.includes(:client, settlements: %i[monthly_report positions]).newest_first

    render json: { payments: payments.map { |payment| Api::PaymentSerializer.call(payment) } }
  end

  # Nothing takes a Payment back, so an amount is never guessed: to_i would book 12 cents for "12.50".
  def create
    client = Client.find(params.expect(:client_id))
    amount = params.expect(payment: [ :amount_in_cents ])[:amount_in_cents]
    unless amount.nil? || amount.is_a?(Integer)
      return render_error("invalid_amount", "amount_in_cents must be an integer, or null to pay everything", :unprocessable_entity)
    end

    payment = Payment.create_for_client(client, amount)
    unless payment
      return render_error("payment_too_low", "It must cover at least one full outstanding settlement", :unprocessable_entity)
    end

    render json: { payment: Api::PaymentSerializer.call(payment) }, status: :created
  end
end
