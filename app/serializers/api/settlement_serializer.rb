class Api::SettlementSerializer
  def self.call(settlement, failed_email:)
    {
      id: settlement.id,
      state: settlement.aasm_state,
      client_id: settlement.client_id,
      client_name: settlement.client.name,
      monthly_report_id: settlement.monthly_report_id,
      monthly_report_title: settlement.monthly_report.title,
      generated_at: settlement.generated_at&.iso8601,
      completed_at: settlement.completed_at&.iso8601,
      paid_at: settlement.paid_at&.iso8601,
      email_sent_at: settlement.email_sent_at&.iso8601,
      email_first_opened_at: settlement.email_first_opened_at&.iso8601,
      failed_email: failed_email && { error: failed_email.exception_class, message: failed_email.message },
      emailable: settlement.emailable?,
      reopenable: settlement.may_reopen?,
      price_in_cents: settlement.price_in_cents,
      positions: settlement.positions.map { |position| Api::SettlementPositionSerializer.call(position) }
    }
  end
end
