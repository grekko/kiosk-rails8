# Active Storage's controllers don't inherit ApplicationController. A direct upload creates a blob,
# so it needs a login (ADR 0003); reads keep their signed, expiring URLs.
Rails.application.config.to_prepare do
  ActiveStorage::DirectUploadsController.include Authentication
end
