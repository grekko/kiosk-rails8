# The Rails 8 login replaces Basic Auth

Status: accepted, 2026-12-16

## Context

The admin UI sat behind HTTP Basic Auth with a one-year signed cookie and no rate limit. On 2026-12-15 the Main Operator decided that every NAS app uses the Rails 8 authentication generator and no Cloudflare Access (Blueprint rails-nas-app, `reference/decisions.md`, the Login and Access bullets; `reference/migrate-off-access.md`, step 1). Kiosk never had Access, so step 1 is all it needs.

## Decision

- `bin/rails generate authentication`: a login page at `/session/new`, `rate_limit to: 10, within: 3.minutes` on the sign-in, and a permanent signed session cookie, so a device logs in once.
- Users come from `seed_users` (email: password) in `config/credentials.yml.enc`; `db/seeds.rb` creates missing ones on every container boot. There is no sign-up and no password reset: the generator's `PasswordsController` and mailer are left out, a password changes in the credentials. Development needs a user too (`seed_users`, or `SEED_USERS="me@example.com:secret" bin/rails db:seed`).
- Everyone was signed out once: the old `kiosk_auth` cookie no longer counts.

### What answers without a login

| Path | Why |
| --- | --- |
| `/external/*` (`External::BaseController`, `allow_unauthenticated_access`) | The Client Page, its Monthly Reports and the Settlement Tracking link: Clients reach them through their private link. |
| `/session/new`, `POST /session` | The login itself. |
| `/up` | Health check for `nas-status` and Docker. |
| `/api/v1/*` | `ActionController::API`, never had the login; its bearer token is its only guard (ADR 0004). |
| `/rails/active_storage/*` | Rails' own controllers, reached only through signed, expiring URLs (report images, invoices). The exception is `POST /rails/active_storage/direct_uploads`: it creates a blob, so it requires a login (`config/initializers/active_storage.rb`). |

## Consequences

- The login is the only guard of the admin UI, so each password is long and random, from the password manager.
- The rate limit keys on `request.remote_ip`, which is the real client through Cloudflare, cloudflared and Thruster (`migrate-off-access.md`, "Does the rate limit see the client?"). It counts in the production cache store, Solid Cache in `storage/production_cache.sqlite3`.
