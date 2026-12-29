module Api
  # Base of the read-write API Claude uses. Its token is `internal_api.token`
  # in the credentials (config/application.rb puts it in config.x.internal_api).
  #
  # Errors keep Kiosk's `{"error": key, "message": …}` shape instead of the
  # Blueprint's `{"errors": […]}` (docs/adr/0004).
  class InternalController < BaseController
    # Payloads are documented explicitly in docs/api.md — no implicit wrapping,
    # which would silently drop nested keys such as `positions`.
    wrap_parameters false

    rescue_from ActiveRecord::RecordNotFound, with: :render_not_found
    rescue_from ActiveRecord::RecordInvalid, with: :render_record_invalid
    rescue_from ActiveRecord::RecordNotDestroyed, with: :render_record_invalid
    rescue_from ActionController::ParameterMissing, with: :render_parameter_missing
    rescue_from AASM::InvalidTransition, with: :render_invalid_transition

    private

    def expected_token = Rails.application.config.x.internal_api.token

    def render_not_found(exception)
      render_error("not_found", exception.message, :not_found)
    end

    def render_record_invalid(exception)
      render_validation_errors(exception.record)
    end

    def render_parameter_missing(exception)
      render_error("parameter_missing", exception.message, :bad_request)
    end

    def render_invalid_transition(exception)
      render_error("invalid_transition", exception.message, :unprocessable_entity)
    end

    def render_validation_errors(record)
      render json: {
        error: "validation_failed",
        message: record.errors.full_messages.to_sentence,
        details: record.errors.to_hash(true)
      }, status: :unprocessable_entity
    end

    # An upload arrives as a file with content. A string would be taken for a signed blob id, "" would remove the
    # attachment, and an empty file would replace a good one: all are refused, with the rest of the request.
    def upload_params(*fields, file:)
      permitted = params.permit(*fields, file)
      if params.key?(file)
        upload = permitted[file]
        raise ActionController::ParameterMissing.new(file) unless upload.is_a?(ActionDispatch::Http::UploadedFile) && upload.size.positive?
      end
      permitted
    end

    # An update that names nothing to change would answer 200 and change nothing. A blank value is a change: it can clear a field.
    def require_change(attributes, names)
      raise ActionController::ParameterMissing.new(names) if attributes.empty?

      attributes
    end

    # Always application/octet-stream: bin/kiosk-api accepts one content type per command, and a file may have any.
    def send_attachment(attachment)
      return render_error("not_found", "No file is attached", :not_found) unless attachment.attached?

      send_data attachment.download, filename: attachment.filename.to_s, type: "application/octet-stream"
    end

    def render_error(error, message, status)
      render json: { error: error, message: message }, status: status
    end
  end
end
