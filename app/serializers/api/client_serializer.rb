class Api::ClientSerializer
  def self.call(client)
    {
      id: client.id,
      name: client.name,
      email: client.email,
      suspended: client.suspended?,
      outstanding_in_cents: client.outstanding_payment_sum_in_cents,
      paid_in_cents: client.paid_sum_in_cents
    }
  end
end
