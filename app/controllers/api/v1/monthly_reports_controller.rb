class Api::V1::MonthlyReportsController < Api::InternalController
  before_action :set_monthly_report, except: %i[ index create ]

  def index
    monthly_reports = MonthlyReport.with_attached_image.includes(settlements: :positions).order(id: :desc)
    monthly_reports = monthly_reports.by_state(params[:state]) if params[:state].present?

    render json: {
      monthly_reports: monthly_reports.map { |report| Api::MonthlyReportSerializer.call(report) }
    }
  end

  def create
    @monthly_report = MonthlyReport.create!(monthly_report_params)

    render_monthly_report(status: :created)
  end

  def update
    @monthly_report.update!(monthly_report_params)

    render_monthly_report
  end

  # Always application/octet-stream: bin/kiosk-api accepts one content type, and the file may be a JPEG, PNG or PDF.
  # The report's image_content_type names the real one.
  def image
    image = @monthly_report.image
    return render_error("not_found", "The monthly report has no file attached", :not_found) unless image.attached?

    send_data image.download, filename: image.filename.to_s, type: "application/octet-stream"
  end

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
