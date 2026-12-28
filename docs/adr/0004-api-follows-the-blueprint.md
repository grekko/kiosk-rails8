# The API follows the Blueprint's api.md

Status: accepted, 2026-12-16. Its last "Kept" point (scope) is replaced by ADR 0006, which also replaces `script/api` and `KioskApi::Client` with `bin/kiosk-api`.

## Context

On 2026-12-13 the Main Operator decided that every NAS app follows the rails-nas-app Blueprint, including its API for Claude (`reference/api.md`). Kiosk's API came first: paths under `/api` with no version, `api.token` in the credentials with an `ENV["API_TOKEN"]` fallback, a 503 when no token was set, a JSON body on the 401, the `Token` scheme as well as `Bearer`, and no rate limit.

## Decision

Adopted, rule by rule:

- **Paths under `/api/v1`** (rule 10), with `GET /api/v1/ping`. `KioskApi::Client` and `script/api` moved in the same change; the create-settlements skill, the only other client, calls `script/api` and needed no change. The old `/api/*` paths are gone.
- **`Api::BaseController < ActionController::API`** (rule 2), the Blueprint's file: `rate_limit to: 60, within: 1.minute, scope: :api` before the token check (rule 5; `scope:` makes one counter for the whole API, where Rails would otherwise key it per controller), counted in Solid Cache (`config.cache_store = :solid_cache_store`), `Bearer` only, a bare 401 with no body for a missing, wrong or unset token (rule 4; the 503 is gone), `secure_compare`.
- **One token, `internal_api.token` in `config/credentials.yml.enc`**, read into `config.x.internal_api.token` (rule 3); no `ENV["API_TOKEN"]` fallback on the server. The Mac's copy is the Keychain item `kiosk-api-token` (rule 9), which `KioskApi::Client` reads unless `API_TOKEN` is set.
- **`Api::InternalController`** holds the token and the error mapping (rules 6, 12): 400, 404, 422, 429.
- **No Access, no token model** (rules 7, 8); the token is a header and `filter_parameters` covers `token` (rule 15).
- **One test proves the 401 for every API route** (`test/controllers/api/v1/authentication_test.rb`) and `ping_controller_test.rb` the wrong, same-length, truncated, empty and unset tokens (rule 16), as steuern does.

Kept, with the reason:

- **Errors stay `{"error": "<key>", "message": "…", "details": {…}}`** instead of `{"errors": ["…"]}` (rule 12). The machine-readable key (`invalid_transition`, `validation_failed`) is what `KioskApi::RequestError#code` exposes and `script/api` prints (`422 invalid_transition: …`), and `docs/api.md` documents each one; a list of messages would lose it. The statuses are the Blueprint's.
- **Amounts stay integer cents** (`price_in_cents`), not fixed-2 strings (rule 11). Integers carry no float error either, which is the rule's aim, and every field name says the unit.
- **Scope stays the settlement workflow** (rule 1): Clients, Drinks and Monthly Reports are read, Settlements and their positions written, Monthly Reports completed. Drinks, Orders, Payments, Clients and Settlement Prices are managed in the browser only, as `docs/api.md` has said since the API began ("Payments are deliberately not part of this API"). A new endpoint for them comes when a Session needs it.

## Does the rate limit see the client?

Yes. Checked 2026-12-16 on the running Kiosk: a request from the Mac to `https://kiosk.grekko.de/api/clients` logged `Started GET … for 2a0a:…`, the Mac's own public IPv6 address, not a Cloudflare, cloudflared or Docker address. Cloudflare appends the client to `X-Forwarded-For`; cloudflared (host network) and Thruster pass it on, and `ActionDispatch::RemoteIp` skips the loopback and private hops as trusted proxies. So each client has its own counter; no setting is needed. Not checked separately: IPv4, which the Blueprint's check on linus (`migrate-off-access.md`, "Does the rate limit see the client?") infers takes the same path. A request to the published port 3001 from the LAN or the tailnet comes from a trusted address, so its own `X-Forwarded-For` decides `remote_ip` there.

## Consequences

- Until a deploy carries this change, the new Keychain token gets 401 and the old paths answer; after it, the old token and the old paths stop working.
- `API_TOKEN` in a checkout's `.env` overrides the Keychain: delete the line, or it sends the old token.
