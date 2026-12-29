class Api::V1::MonthlyReportsController < Api::InternalController
  before_action :set_monthly_report, except: %i[ index create ]

  def index
    monthly_reports = MonthlyReport.with_attached_image.includes(settlements: :positions).order(id: :desc)
    monthly_reports = monthly_reports.by_state(params[:state]) if params[:state].present?

    render json: {
      monthly_reports: monthly_reports.map { |report| Api::MonthlyReportSerializer.call(report) }
    }
  end

  # Nothing deletes a Monthly Report, so an empty one, such as from a body nested under "monthly_report", isn't created.
  def create
    raise ActionController::ParameterMissing.new("title, description or image") if monthly_report_params.values.all?(&:blank?)

    @monthly_report = MonthlyReport.create!(monthly_report_params)

    render_monthly_report(status: :created)
  end

  def update
    @monthly_report.update!(require_change(monthly_report_params, "title, description or image"))

    render_monthly_report
  end

  # The report's image_content_type names the real type.
  def image = send_attachment(@monthly_report.image)

  def complete
    @monthly_report.complete!

    render_monthly_report
  end

  def reopen
    @monthly_report.reopen!

    render_monthly_report
  end

  def complete_settlements
    render json: { completed_settlement_ids: @monthly_report.complete_settlements!.map(&:id) }
  end

  def schedule_settlement_emails
    render json: { scheduled_emails: @monthly_report.schedule_settlement_emails! }
  end

  private

  def set_monthly_report
    @monthly_report = MonthlyReport.find(params.expect(:id))
  end

  def render_monthly_report(status: :ok)
    render json: { monthly_report: Api::MonthlyReportSerializer.call(@monthly_report) }, status: status
  end

  # Flat, not under "monthly_report": bin/kiosk-api sends an upload as multipart fields
  def monthly_report_params = upload_params(:title, :description, file: :image)
end
