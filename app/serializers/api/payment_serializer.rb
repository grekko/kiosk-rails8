class Api::PaymentSerializer
  def self.call(payment)
    {
      id: payment.id,
      client_id: payment.client_id,
      client_name: payment.client.name,
      amount_in_cents: payment.amount_in_cents,
      created_at: payment.created_at.iso8601,
      settlements: payment.settlements.map do |settlement|
        { id: settlement.id, monthly_report_title: settlement.monthly_report.title, price_in_cents: settlement.price_in_cents }
      end
    }
  end
end
