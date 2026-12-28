require "test_helper"
require_relative "../test_helpers/api_parity"

load Rails.root.join("bin/kiosk-api").to_s unless defined?(KioskApi)

# ADR 0006: what the web UI offers, the JSON API and bin/kiosk-api offer too. This file is the app's own part of the
# check: test/test_helpers/api_parity.rb holds the checks and explains each constant.
#
# A new web route that fails here gets an endpoint and a command, or, with a reason that is also in ADR 0006, a line in
# EXCEPTIONS. The test sees routes only: compare parameters and what a page shows by hand.
class ApiParityTest < ActionDispatch::IntegrationTest
  include ApiParity

  CLI = KioskApi
  ADR = "docs/adr/0006-*.md".freeze

  EXCEPTIONS = {
    "sessions#new" => "signing in: not an operation on Kiosk's data",
    "sessions#create" => "signing in",
    "sessions#destroy" => "signing out",
    "external/client#show" => "the Client's own page, reached through a private link",
    "external/monthly_reports#show" => "the Client's view of a report's file, reached through the same link",
    "external/settlement_tracking#show" => "the link in the Settlement Email: records that the Client opened it"
  }.freeze
  TEMPORARY = {}.freeze
  TWINS = {
    "settlements#schedule_email" => "settlements#send_email",
    "settlements#filtered" => "settlements#index"
  }.freeze
end
