class Api::V1::SettlementsController < Api::InternalController
  before_action :set_settlement, only: %i[ show update destroy complete reopen send_email retry_email ]

  def index
    settlements = Settlement.includes(:client, :monthly_report, positions: :drink).newest_first
    settlements = settlements.where(client_id: params[:client_id]) if params[:client_id].present?
    settlements = settlements.where(monthly_report_id: params[:monthly_report_id]) if params[:monthly_report_id].present?
    settlements = settlements.where(aasm_state: params[:state]) if params[:state].present?

    failed_emails = Settlement.failed_email_executions

    render json: {
      settlements: settlements.map { |settlement| Api::SettlementSerializer.call(settlement, failed_email: failed_emails[settlement.id]) }
    }
  end

  def show
    render_settlement
  end

  def create
    attributes = create_params
    positions = attributes.delete(:positions) || []
    @settlement = Settlement.new(attributes)

    Settlement.transaction do
      @settlement.save!
      positions.each { |position| @settlement.positions.create!(position) }
    end

    @settlement.positions.reload
    render_settlement(status: :created)
  end

  def update
    @settlement.update!(update_params)

    render_settlement
  end

  def destroy
    @settlement.destroy!

    head :no_content
  end

  def complete
    @settlement.complete!

    render_settlement
  end

  def reopen
    @settlement.reopen!

    render_settlement
  end

  def send_email
    return render_validation_errors(@settlement) unless @settlement.schedule_email_delivery

    render_settlement
  end

  def retry_email
    unless @settlement.retry_failed_email
      return render_error("no_failed_email", "There is no failed email to retry", :unprocessable_entity)
    end

    render_settlement
  end

  private

  def set_settlement
    @settlement = Settlement.includes(:client, :monthly_report, positions: :drink).find(params.expect(:id))
  end

  def render_settlement(status: :ok)
    failed_email = Settlement.failed_email_executions[@settlement.id]

    render json: { settlement: Api::SettlementSerializer.call(@settlement, failed_email:) }, status: status
  end

  def create_params
    params.expect(
      settlement: [ :client_id, :monthly_report_id, :generated_at, :paid_at, positions: [ [ :drink_id, :amount ] ] ]
    )
  end

  def update_params
    params.expect(settlement: [ :client_id, :monthly_report_id, :generated_at, :paid_at ])
  end
end
