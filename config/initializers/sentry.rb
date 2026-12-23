# Sentry error tracking with sentry-rails 7.3 / sentry-ruby 7.3 (blueprint rails-nas-app, from grekko.invoicing ADR-012).
#
# DSN from credentials (`sentry_dsn`). Production only, so the dev server, test suite
# and any script that loads config/environment never report to the production project.
# Param filtering and the scrubbers sit above the production guard: sensitive fields never
# reach logs either, and test/initializers/sentry_scrub_test.rb can reach the scrubbers.

# The app's one list of sensitive params, filtered from logs, request params, job args,
# session and breadcrumbs. Extend it with every sensitive column this app adds.
SENTRY_PII_PARAMS = %w[
  password password_confirmation token
  email email_address phone
  first_name last_name name
  street city postal_code country
  iban bic
  access_uuid
].freeze

Rails.application.config.filter_parameters |= SENTRY_PII_PARAMS.map(&:to_sym)

# Belt-and-braces for strings in exception messages and breadcrumbs. Patterns must match
# inside file names (`Statement_DE89..._2026.pdf`): `_` is a word character, so bound
# identifiers with lookarounds like `(?<![A-Za-z\d])\d{10}(?!\d)`, never `\b`.
SENTRY_IBAN_REGEX  = /(?<![A-Za-z\d])[A-Z]{2}\d{2}[A-Z0-9]{10,30}(?![A-Za-z\d])/
SENTRY_EMAIL_REGEX = /[\w.+-]+@[\w.-]+\.\w{2,}/

# Links that work without a login: the client page, email tracking, attachments (with file name).
SENTRY_LINK_REGEX = %r{(/external/|/rails/active_storage/)[^?#\s"]+}

SENTRY_SCRUB = lambda do |value|
  case value
  when String then value.gsub(SENTRY_IBAN_REGEX, "[iban]").gsub(SENTRY_EMAIL_REGEX, "[email]").gsub(SENTRY_LINK_REGEX, '\\1[filtered]')
  when Hash then value.transform_values { |v| SENTRY_SCRUB.call(v) }
  when Array then value.map { |v| SENTRY_SCRUB.call(v) }
  else value
  end
end

SENTRY_BEFORE_SEND = lambda do |event, _hint|
  # A failed `bin/rails runner` (an agent's ad-hoc check via nas-exec) is no production error.
  return nil if event.tags[:source] == "runner"

  event.request.url = SENTRY_SCRUB.call(event.request.url) if event.request
  event.transaction = SENTRY_SCRUB.call(event.transaction)
  event.message = SENTRY_SCRUB.call(event.message) # capture_message text
  event.exception&.values&.each { |ex| ex.value = SENTRY_SCRUB.call(ex.value) }
  # Active Support breadcrumbs carry their content in data (send_file: data.path)
  event.breadcrumbs&.each do |crumb|
    crumb.message = SENTRY_SCRUB.call(crumb.message)
    crumb.data = SENTRY_SCRUB.call(crumb.data)
  end
  event
end

SENTRY_CONFIGURE = lambda do |config|
  # Baked into the image at build time as the short git SHA.
  config.release = ENV["GIT_SHA"].presence
  config.environment = Rails.env
  config.breadcrumbs_logger = [ :active_support_logger, :http_logger ]
  # No tracing. The default data_collection sends no IPs, cookies, bodies or user data;
  # request headers (User-Agent, Referer with its query string, ...) are switched off here.
  config.data_collection.http_headers.request.mode = :off

  # sentry-rails ships Rails logs by default and before_send doesn't scrub them
  config.rails.structured_logging.enabled = false

  config.before_send = SENTRY_BEFORE_SEND
end

return unless Rails.env.production?

dsn = Rails.application.credentials.sentry_dsn
return if dsn.blank?

Sentry.init do |config|
  config.dsn = dsn
  SENTRY_CONFIGURE.call(config)
end
