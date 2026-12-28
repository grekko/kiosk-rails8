# Kiosk JSON API

An internal, read/write JSON API for clients and settlements. It exposes the
whole settlement workflow: look up clients, create a settlement with its
positions, edit it, complete it (or reopen it to fix a mistake), and send the
settlement email.

Everything lives under `/api/v1` and speaks JSON only — no HTML, no cookies, no
CSRF token.

## Authentication

Every request needs the bearer token:

```
Authorization: Bearer <token>
```

The server reads it from `internal_api.token` in `config/credentials.yml.enc`
(`config.x.internal_api.token`). Without one the API is closed: every request
answers `401`. A missing, wrong or truncated token answers `401` with no body,
so the answer never says which part failed. Requests are limited to 60 a minute
per address across the whole API (`429`), counted before the token is checked,
in the production cache (Solid Cache).

The token grants full access to all endpoints below; there is no per-client
scoping. Treat it like the admin password. Rotation: a new value into the
credentials and the shared logins, then a deploy (ADR 0004).

### From a Claude Session

The Mac's copy of the token is the shared login `kiosk-api-token`, read with
`~/.claude/skills/access/login read kiosk-api-token`.
`script/api` and `KioskApi::Client` run that command unless `API_TOKEN` is set (an
`API_TOKEN` line in `.env` wins, so delete an old one). With curl, keep the
token out of argv:

```bash
hdrs() { printf 'header = "Authorization: Bearer %s"\n' "$(~/.claude/skills/access/login read kiosk-api-token)"; }
curl -s -w '\n%{http_code}\n' -K <(hdrs) https://kiosk.grekko.de/api/v1/ping
```

`curl -s -o /dev/null -w '%{http_code}' https://kiosk.grekko.de/api/v1/ping`
prints `401` without the token; the call above prints `{"ok":true}` and `200`.

## Conventions

- Base URL: `https://<host>/api/v1` (locally `http://localhost:3050/api/v1`).
- Request bodies are JSON; send `Content-Type: application/json`.
- All amounts are integers in **cents**. All timestamps are ISO 8601;
  `generated_at` is a plain date (`YYYY-MM-DD`).
- Successful responses wrap the payload in a top-level key (`clients`,
  `settlement`, `position`, …).
- A settlement's `state` is one of `draft`, `completed`, `paid`.

### Errors

Errors always look like this:

```json
{
  "error": "validation_failed",
  "message": "Client must have an email address",
  "details": { "base": ["Client must have an email address"] }
}
```

`details` is only present on validation errors.

| Status | `error`               | Meaning                                                        |
| ------ | --------------------- | -------------------------------------------------------------- |
| 400    | `parameter_missing`   | Required top-level key (e.g. `settlement`) missing from the body |
| 401    | (no body)             | Missing or wrong token, or none configured                      |
| 404    | `not_found`           | Unknown id                                                      |
| 422    | `validation_failed`   | Record invalid (unknown `client_id`, missing `generated_at`, settlement no longer a draft, …) |
| 422    | `invalid_transition`  | State machine refused the transition (e.g. completing twice)    |
| 429    | (no body)             | More than 60 requests a minute from one address, counted across the whole API |

## Endpoints

### `GET /api/v1/ping`

`{"ok": true}`: proves the token and the path through the tunnel, touches no data.

### `GET /api/v1/clients`

Lists all clients.

Query parameters:

| Name     | Description                                     |
| -------- | ----------------------------------------------- |
| `active` | `true` returns only clients that are not suspended |

```bash
curl -H "Authorization: Bearer $KIOSK_API_TOKEN" \
     https://kiosk.example.com/api/v1/clients
```

```json
{
  "clients": [
    { "id": 1, "name": "Alice", "email": "alice@example.com", "suspended": false },
    { "id": 2, "name": "Bob", "email": null, "suspended": true }
  ]
}
```

A client without an `email` cannot receive settlement mails — `send_email` will
return `422` for it.

### `GET /api/v1/drinks`

Lists drinks, needed to build settlement positions.

```json
{
  "drinks": [
    {
      "id": 7,
      "name": "Pils",
      "price_in_cents": 120,
      "current_settlement_price_in_cents": 150
    }
  ]
}
```

`current_settlement_price_in_cents` is what a position created today would be
priced at (`price_in_cents` unless a settlement price overrides it). Positions
are priced from the drink price valid at the settlement's `generated_at`, so a
backdated settlement may use a different price.

### `GET /api/v1/monthly_reports`

Lists monthly reports, newest first. Every settlement belongs to one.

Query parameter: `state` (`draft` | `completed`). Without it, drafts and
completed reports are listed together; an unknown state returns an empty list.

```json
{
  "monthly_reports": [
    {
      "id": 4,
      "title": "Januar 2026",
      "description": "…",
      "state": "completed",
      "completed_at": "2026-02-05T18:30:00Z",
      "image_url": "https://kiosk.example.com/rails/active_storage/…/inventur.jpg",
      "image_filename": "inventur.jpg",
      "image_content_type": "image/jpeg",
      "created_at": "2026-02-01T09:00:00Z"
    }
  ]
}
```

```bash
curl -H "Authorization: Bearer $KIOSK_API_TOKEN" \
     "https://kiosk.example.com/api/v1/monthly_reports?state=draft"
```

A report can have one file attached (the inventory sheet). Despite the field
names it is not always an image — scans are uploaded as PDFs, so check
`image_content_type` before rendering. All three fields are `null` when there
is no attachment. The URL is a short-lived,
already-signed storage link: fetch it **without** the API token, and fetch it
soon — it expires within minutes, so re-read the report instead of storing it.

Monthly reports are created and edited in the web UI; the API only lists them,
exposes the image and flips the completion marker.

### `POST /api/v1/monthly_reports/:id/complete`

### `POST /api/v1/monthly_reports/:id/reopen`

Marks a report as completed — done by hand once every settlement of that month
exists — or moves it back to `draft`. Nothing switches automatically, and both
directions are always allowed, so completing twice or reopening a draft is a
no-op rather than an error. The state is a filter marker only: it neither hides
the report nor locks its settlements.

Both return the updated report:

```json
{
  "monthly_report": {
    "id": 4,
    "title": "Januar 2026",
    "description": "…",
    "state": "completed",
    "completed_at": "2026-02-05T18:30:00Z",
    "image_url": null,
    "image_filename": null,
    "image_content_type": null,
    "created_at": "2026-02-01T09:00:00Z"
  }
}
```

### `GET /api/v1/settlements`

Lists settlements, newest first, each with its positions.

Query parameters: `client_id`, `monthly_report_id`, `state`
(`draft` | `completed` | `paid`).

```bash
curl -H "Authorization: Bearer $KIOSK_API_TOKEN" \
     "https://kiosk.example.com/api/v1/settlements?client_id=1&state=draft"
```

### `GET /api/v1/settlements/:id`

Returns one settlement.

```json
{
  "settlement": {
    "id": 42,
    "state": "draft",
    "client_id": 1,
    "client_name": "Alice",
    "monthly_report_id": 4,
    "monthly_report_title": "Januar 2026",
    "generated_at": "2026-01-31",
    "completed_at": null,
    "paid_at": null,
    "email_sent_at": null,
    "email_first_opened_at": null,
    "price_in_cents": 360,
    "positions": [
      {
        "id": 91,
        "settlement_id": 42,
        "drink_id": 7,
        "drink_name": "Pils",
        "amount": 3,
        "price_in_cents": 360
      }
    ]
  }
}
```

`price_in_cents` on the settlement is the sum of its positions.

### `POST /api/v1/settlements`

Creates a settlement, optionally with its positions in the same call. Positions
are priced by the server; sending a price is not possible.

| Field                          | Required | Notes                                   |
| ------------------------------ | -------- | --------------------------------------- |
| `settlement.client_id`         | yes      |                                         |
| `settlement.monthly_report_id` | yes      |                                         |
| `settlement.generated_at`      | yes      | `YYYY-MM-DD`, drives position pricing   |
| `settlement.paid_at`           | no       | Timestamp; normally set through payments |
| `settlement.positions[]`       | no       | `drink_id` + `amount`                   |

```bash
curl -X POST \
     -H "Authorization: Bearer $KIOSK_API_TOKEN" \
     -H "Content-Type: application/json" \
     -d '{
           "settlement": {
             "client_id": 1,
             "monthly_report_id": 4,
             "generated_at": "2026-01-31",
             "positions": [
               { "drink_id": 7, "amount": 3 },
               { "drink_id": 9, "amount": 1 }
             ]
           }
         }' \
     https://kiosk.example.com/api/v1/settlements
```

`201 Created` with the settlement (same shape as `GET`). The settlement starts
in state `draft`. Creation is atomic: if one position is invalid, nothing is
created and the response is `422`.

### `PATCH /api/v1/settlements/:id`

Updates `client_id`, `monthly_report_id`, `generated_at` or `paid_at`. Positions
are managed through their own endpoints.

```bash
curl -X PATCH \
     -H "Authorization: Bearer $KIOSK_API_TOKEN" \
     -H "Content-Type: application/json" \
     -d '{"settlement": {"generated_at": "2026-02-28"}}' \
     https://kiosk.example.com/api/v1/settlements/42
```

`200 OK` with the updated settlement.

Only a `draft` settlement accepts changes to `client_id`, `monthly_report_id` or
`generated_at`. On a `completed` or `paid` settlement the response is `422` /
`validation_failed`, e.g.
`"message": "Generated at can no longer be changed once the settlement is completed"`.

Note: changing `generated_at` does **not** re-price existing positions — prices
are captured when a position is created. Delete and recreate positions if the
pricing date matters.

### Positions of a completed settlement

Positions can only be added, updated or deleted while the settlement is a
`draft`. On a `completed` or `paid` settlement, all three position endpoints
below return `422` / `validation_failed` with
`"message": "Settlement is completed, its positions can no longer be changed"`.

### `POST /api/v1/settlements/:id/positions`

Adds a position. The price is derived from the drink price valid at the
settlement's `generated_at`.

```bash
curl -X POST \
     -H "Authorization: Bearer $KIOSK_API_TOKEN" \
     -H "Content-Type: application/json" \
     -d '{"position": {"drink_id": 7, "amount": 3}}' \
     https://kiosk.example.com/api/v1/settlements/42/positions
```

```json
{
  "position": {
    "id": 91,
    "settlement_id": 42,
    "drink_id": 7,
    "drink_name": "Pils",
    "amount": 3,
    "price_in_cents": 360
  }
}
```

### `PATCH /api/v1/settlements/:settlement_id/positions/:id`

Updates `drink_id` and/or `amount`. Note that updating does not re-derive the
price — set `amount` at creation time, or delete and recreate the position, when
the price must follow.

### `DELETE /api/v1/settlements/:settlement_id/positions/:id`

`204 No Content`.

### `POST /api/v1/settlements/:id/complete`

Moves the settlement from `draft` to `completed` and stamps `completed_at`.
Completed settlements are what the client's outstanding balance is computed
from.

```bash
curl -X POST -H "Authorization: Bearer $KIOSK_API_TOKEN" \
     https://kiosk.example.com/api/v1/settlements/42/complete
```

`200 OK` with the settlement. Calling it on a settlement that is not `draft`
returns `422` / `invalid_transition`.

### `POST /api/v1/settlements/:id/reopen`

Moves a `completed` settlement back to `draft` and clears `completed_at`, so a
mistake can be fixed. Completing it again stamps a fresh `completed_at`.

```bash
curl -X POST -H "Authorization: Bearer $KIOSK_API_TOKEN" \
     https://kiosk.example.com/api/v1/settlements/42/reopen
```

`200 OK` with the settlement. It is refused with `422` / `invalid_transition`
once the client has seen or paid the amount:

- paid: `"Event 'reopen' cannot transition from 'paid'."`
- email sent: `"Event 'reopen' cannot transition from 'completed'. Failed callback(s): [:email_not_sent?]."`

A `draft` settlement is refused the same way (`… from 'draft'.`).

### `POST /api/v1/settlements/:id/send_email`

Enqueues the settlement email to the client and stamps `email_sent_at`.
Delivery happens in the background (Solid Queue), so a `200` means "queued",
not "in the inbox".

```bash
curl -X POST -H "Authorization: Bearer $KIOSK_API_TOKEN" \
     https://kiosk.example.com/api/v1/settlements/42/send_email
```

`200 OK` with the settlement (now carrying `email_sent_at`).

Returns `422` / `validation_failed` when

- the settlement is still a draft (`"Only a completed or paid settlement can be emailed"`),
- the client has no email address (`"Client must have an email address"`), or
- the mail was already sent (`"Email sent at must be blank"`).

Complete the settlement first, then send: a draft may still change and is not
shown on the client's page, so its email would link to nothing. The
already-sent rule makes this endpoint safe against accidental double sends: a
retry never mails the client twice.

`email_first_opened_at` is filled in later, when the client opens the mail.

## The typical workflow

```bash
export KIOSK_API_TOKEN=…
export KIOSK_API=https://kiosk.example.com/api/v1
AUTH="Authorization: Bearer $KIOSK_API_TOKEN"
JSON="Content-Type: application/json"

# 1. Who can be settled, and against which report?
curl -s -H "$AUTH" "$KIOSK_API/clients?active=true"
curl -s -H "$AUTH" "$KIOSK_API/monthly_reports"
curl -s -H "$AUTH" "$KIOSK_API/drinks"

# 2. Create the settlement including its positions
SETTLEMENT_ID=$(curl -s -X POST -H "$AUTH" -H "$JSON" \
  -d '{"settlement":{"client_id":1,"monthly_report_id":4,"generated_at":"2026-01-31",
       "positions":[{"drink_id":7,"amount":3}]}}' \
  "$KIOSK_API/settlements" | jq -r .settlement.id)

# 3. Correct it if needed
curl -s -X POST -H "$AUTH" -H "$JSON" \
  -d '{"position":{"drink_id":9,"amount":1}}' \
  "$KIOSK_API/settlements/$SETTLEMENT_ID/positions"

# 4. Complete it
curl -s -X POST -H "$AUTH" "$KIOSK_API/settlements/$SETTLEMENT_ID/complete"

# 5. Mail it to the client
curl -s -X POST -H "$AUTH" "$KIOSK_API/settlements/$SETTLEMENT_ID/send_email"

# 6. Once every settlement of that month exists, mark the report as completed
curl -s -X POST -H "$AUTH" "$KIOSK_API/monthly_reports/4/complete"
```

Payments are deliberately not part of this API — settle and mail here, book
payments in the web UI.

## Calling the API from this repo

`KioskApi::Client` (`lib/kiosk_api/client.rb`) is a dependency-free
(`net/http`) wrapper. It reads the token from `API_TOKEN` or else the shared login
`kiosk-api-token` (`~/.claude/skills/access/login read`), and the host from `KIOSK_API_URL`, unwraps the top-level response key, and raises
`KioskApi::RequestError` (with `#status`, `#code`, `#body`) on any non-2xx.

```ruby
client = KioskApi::Client.new                      # or: .new(url:, token:)

client.clients(active: true)                       # => [ { "id" => 1, … }, … ]
client.drinks
client.monthly_reports(state: "draft")
client.complete_monthly_report(4)
client.reopen_monthly_report(4)
client.monthly_report_image(4)                     # => [ "inventur.jpg", "\xFF\xD8…" ] or nil
client.settlements(client_id: 1, state: "draft")
client.settlement(42)

settlement = client.create_settlement(
  client_id: 1, monthly_report_id: 4, generated_at: "2026-01-31",
  positions: [ { drink_id: 7, amount: 3 } ]
)

client.update_settlement(settlement["id"], generated_at: "2026-02-28")
client.add_position(settlement["id"], drink_id: 9, amount: 1)
client.update_position(settlement["id"], position_id, amount: 2)
client.delete_position(settlement["id"], position_id)
client.complete_settlement(settlement["id"])
client.reopen_settlement(settlement["id"])
client.send_settlement_email(settlement["id"])
```

It needs no Rails: `ruby -r./lib/kiosk_api -r./lib/kiosk_api/client -e …` works,
and inside `bin/rails console` it is autoloaded.

### `script/api`

The same thing as a CLI, printing pretty JSON. It loads `.env` itself and
otherwise takes the token from the shared login, so it works straight from a
checkout:

```bash
script/api clients --active
script/api drinks
script/api monthly-reports --state draft
script/api settlements --client-id 1 --state draft
script/api settlement 42

script/api complete-report 4
script/api reopen-report 4
script/api report-image 4 --output inventur.jpg   # writes the file, prints a summary

script/api create-settlement --client-id 1 --monthly-report-id 4 \
                             --generated-at 2026-01-31 --positions 7:3,9:1
script/api update-settlement 42 --generated-at 2026-02-28
script/api add-position 42 --drink-id 9 --amount 1
script/api update-position 42 91 --amount 2
script/api delete-position 42 91
script/api complete 42
script/api reopen 42
script/api send-email 42
```

`--positions` takes `DRINK_ID:AMOUNT` pairs separated by commas. Errors print
the API's message to stderr and exit non-zero, e.g.

```
422 invalid_transition: Event 'complete' cannot transition from 'completed'.
```

Run `script/api` without arguments for the full usage. To point it at a local
server: `KIOSK_API_URL=http://localhost:3050 script/api clients`.
