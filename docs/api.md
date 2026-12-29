# Kiosk JSON API

An internal, read/write JSON API that covers everything the web UI does (ADR
0006, which also lists the exceptions). A Claude Session calls it with
`bin/kiosk-api`, see "From a Claude Session".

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

`bin/kiosk-api COMMAND` has one command per endpoint and prints the whole JSON
answer; `bin/kiosk-api --help` lists the commands, their options and an example
for each `--json` body. It needs no Rails and works from a worktree.

```bash
bin/kiosk-api ping                                  # {"ok": true}
bin/kiosk-api settlements --client-id 1 --state draft
bin/kiosk-api report-image 4 --output inventur.jpg  # {"saved": "inventur.jpg", "bytes": 48213}
bin/kiosk-api add-position 42 --json - <<'JSON'
{"position": {"drink_id": 9, "amount": 1}}
JSON
bin/kiosk-api update-position 91 --json body.json   # by the position's own id
bin/kiosk-api send-email 42 --confirm               # refused without --confirm
```

- It talks to production. Reading is free, a write needs the Main Operator's
  request for that change.
- These can't be undone and are refused without `--confirm`, which is added only
  when the Main Operator asked for exactly that step: `create-payment`,
  `send-email`, `schedule-settlement-emails`, `retry-email`,
  `delete-settlement`, `delete-position`, `replace-report-image`,
  `replace-order-invoice`. The last two also attach a first file; one that was
  there is deleted for good.
- The token is the shared login `kiosk-api-token`, which it reads with
  `~/.claude/skills/access/login read kiosk-api-token`, or `KIOSK_API_TOKEN`
  when that is set. `.env` is not read.
- A local server needs both variables, the login's token goes only to
  production: `KIOSK_API_URL=http://localhost:3050 KIOSK_API_TOKEN=… bin/kiosk-api clients`.
  Its token comes from the credentials (`internal_api.token`); without the
  master key it has none and answers `401` to everything.
- A refused request exits 1 and prints `HTTP 422` (or its status) and the JSON
  body on stderr.

`curl -s -o /dev/null -w '%{http_code}' https://kiosk.grekko.de/api/v1/ping`
prints `401`: the app answers, and nothing stands in front of it.

## Conventions

- Base URL: `https://<host>/api/v1` (locally `http://localhost:3050/api/v1`).
- Request bodies are JSON; send `Content-Type: application/json`. The exception
  is an upload, see "Uploads".
- All prices and sums are integers in **cents**. All timestamps are ISO 8601;
  `generated_at`, `ordered_at` and `valid_from` are plain dates (`YYYY-MM-DD`).
- Prices, deposits and amounts are whole numbers: `1.5` is refused with `422`. A
  price or deposit left out when a drink, a settlement price or an order's
  position is created is `0`.
- Successful responses wrap the payload in a top-level key (`clients`,
  `settlement`, `position`, …).
- A settlement's `state` is one of `draft`, `completed`, `paid`.

### Uploads

A report's `image` and an order's `invoice` are sent as `multipart/form-data`
with **flat** fields (`title`, `description`, `image`; `ordered_at`, `invoice`),
not under `monthly_report` or `order`, because that is how `bin/kiosk-api` sends
a file. It sends the file under a fixed name (`report`, `invoice.pdf`), so the
original file name is lost. The content type is read from the content. Only a
file with content is taken: a string, an empty value or an empty file in its place
is a `400` / `parameter_missing` for the whole request, so nothing is changed.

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
| 400    | `parameter_missing`   | Required top-level key (e.g. `settlement`) missing from the body, or a new monthly report without any field |
| 401    | (no body)             | Missing or wrong token, or none configured                      |
| 404    | `not_found`           | Unknown id                                                      |
| 422    | `validation_failed`   | Record invalid (unknown `client_id`, missing `generated_at`, settlement no longer a draft, …) |
| 422    | `invalid_transition`  | State machine refused the transition (e.g. completing twice)    |
| 422    | `payment_too_low`     | No outstanding settlement is covered by this amount, or none exists |
| 422    | `invalid_amount`      | A payment's amount is neither an integer nor `null`             |
| 422    | `no_failed_email`     | `retry_email` on a settlement whose mail didn't fail            |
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

```json
{
  "clients": [
    { "id": 1, "name": "Alice", "email": "alice@example.com", "suspended": false,
      "outstanding_in_cents": 360, "paid_in_cents": 1200 },
    { "id": 2, "name": "Bob", "email": null, "suspended": true,
      "outstanding_in_cents": 0, "paid_in_cents": 0 }
  ]
}
```

A client without an `email` cannot receive settlement mails — `send_email` will
return `422` for it. `outstanding_in_cents` is the sum of the client's
`completed` settlements, `paid_in_cents` of the `paid` ones. The link to the
client's own page is left out on purpose (ADR 0006).

### `POST /api/v1/clients`, `PATCH /api/v1/clients/:id`

`{"client": {"name": "Alice", "email": "alice@example.com"}}`. `name` is
required, `email` must be unique, `null` clears it. Answers `{"client": {…}}`,
`201` when created.

### `POST /api/v1/clients/:id/suspend`, `POST /api/v1/clients/:id/reinstate`

Each takes the other back. Answers the client.

### `GET /api/v1/payments`

Lists payments, newest first, each with the settlements it paid.

```json
{
  "payments": [
    {
      "id": 12,
      "client_id": 1,
      "client_name": "Alice",
      "amount_in_cents": 1000,
      "created_at": "2026-02-10T18:00:00Z",
      "settlements": [
        { "id": 42, "monthly_report_title": "Januar 2026", "price_in_cents": 1000 }
      ]
    }
  ]
}
```

### `POST /api/v1/clients/:client_id/payments`

`{"payment": {"amount_in_cents": 1500}}` books a payment and marks the client's
`completed` settlements `paid`, oldest first, as far as the amount covers whole
ones. `null` pays all of them; a missing amount is a `400`.

`201` with `{"payment": {…}}` as above. `amount_in_cents` in the answer is what
was booked: the sum of the settlements it paid, so it can be less than what was
sent.

**Nothing takes a payment back**, and a repeated call pays the next settlements.
When no answer came, read `payments` before trying again.

### `GET /api/v1/drinks`

Lists drinks with their prices.

```json
{
  "drinks": [
    {
      "id": 7,
      "name": "Pils",
      "price_in_cents": 120,
      "current_settlement_price_in_cents": 150,
      "has_current_settlement_price": true
    }
  ]
}
```

`current_settlement_price_in_cents` is what a position created today would be
priced at: the current settlement price, or `price_in_cents` when
`has_current_settlement_price` is `false`. Positions
are priced from the drink price valid at the settlement's `generated_at`, so a
backdated settlement may use a different price.

### `POST /api/v1/drinks`, `PATCH /api/v1/drinks/:id`

`{"drink": {"name": "Pils", "price_in_cents": 120}}`. Answers `{"drink": {…}}`.

### `GET /api/v1/settlement_prices`

Lists the active settlement prices.

```json
{
  "settlement_prices": [
    {
      "id": 3,
      "drink_id": 7,
      "drink_name": "Pils",
      "price_in_cents": 150,
      "valid_from": "2026-01-01",
      "deactivated_at": null
    }
  ]
}
```

### `POST /api/v1/settlement_prices`, `PATCH /api/v1/settlement_prices/:id`

`{"settlement_price": {"drink_id": 7, "price_in_cents": 150, "valid_from": "2026-01-01"}}`.
Answers `{"settlement_price": {…}}`.

### `POST /api/v1/settlement_prices/:id/deactivate`

Answers the price with its `deactivated_at`; the list no longer shows it. A new
price with the same values restores it.

### `GET /api/v1/inventory`

The stock and the sums of the web UI's start page.

```json
{
  "inventory": {
    "drinks": [
      {
        "id": 7,
        "name": "Pils",
        "ordered_count": 20,
        "settled_count": 6,
        "remaining_count": 14,
        "purchase_price_in_cents": 1680,
        "selling_price_in_cents": 2100
      }
    ],
    "ordered_in_cents": 2000,
    "settled_in_cents": 240,
    "unsettled_in_cents": 360
  }
}
```

A drink's two prices value its remaining count. `settled_in_cents` sums the
`paid` settlements, `unsettled_in_cents` ("Open" on the page) the `completed`
ones. The page's "Status" is `settled_in_cents` minus `ordered_in_cents`.

### `GET /api/v1/orders`

Lists orders, newest first, with their positions.

```json
{
  "orders": [
    {
      "id": 5,
      "ordered_at": "2026-01-15",
      "price_in_cents": 2400,
      "deposit_in_cents": 300,
      "total_price_in_cents": 2700,
      "invoice_filename": "invoice.pdf",
      "positions": [
        {
          "id": 31,
          "order_id": 5,
          "drink_id": 7,
          "drink_name": "Pils",
          "amount": 20,
          "price_in_cents": 2400,
          "deposit_in_cents": 300,
          "total_price_in_cents": 2700
        }
      ]
    }
  ]
}
```

`invoice_filename` is `null` when no invoice is attached.

### `GET /api/v1/orders/:id/invoice`

The attached invoice, always as `application/octet-stream`. `404` when none is
attached. `bin/kiosk-api order-invoice 5 --output invoice.pdf` saves it.

### `POST /api/v1/orders`, `PATCH /api/v1/orders/:id`

Flat fields `ordered_at` and `invoice` (see "Uploads"); a new invoice replaces
the old one. Answers `{"order": {…}}`. An update that names neither field is a
`400` / `parameter_missing`.

### `POST /api/v1/orders/:order_id/positions`, `PATCH /api/v1/order_positions/:id`

`{"position": {"drink_id": 7, "amount": 20, "price_in_cents": 2400, "deposit_in_cents": 300}}`.
Price and deposit are for the whole line. Answers `{"position": {…}}`.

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
      "overall_amount": 87,
      "image_filename": "inventur.jpg",
      "image_content_type": "image/jpeg",
      "created_at": "2026-02-01T09:00:00Z"
    }
  ]
}
```

`overall_amount` is the number of drinks in all its settlements.

A report can have one file attached (the inventory sheet). Despite the field
names it is not always an image — scans are uploaded as PDFs, so check
`image_content_type` before rendering. Both fields are `null` when there is no
attachment. `GET …/image` below answers the file.

### `POST /api/v1/monthly_reports`, `PATCH /api/v1/monthly_reports/:id`

Flat fields `title`, `description` and `image` (see "Uploads"); a new file
replaces the old one. Answers `{"monthly_report": {…}}`. Creating a report with
none of the three is a `400` / `parameter_missing`, because nothing deletes one;
so is an update that names none of them (a blank `description` is a field, and clears it).

### `GET /api/v1/monthly_reports/:id/image`

The attached file, always as `application/octet-stream`; `image_content_type` in
the list names its real type. `404` when nothing is attached.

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
    "overall_amount": 87,
    "image_filename": null,
    "image_content_type": null,
    "created_at": "2026-02-01T09:00:00Z"
  }
}
```

### `POST /api/v1/monthly_reports/:id/complete_settlements`

Completes every `draft` settlement of the report and answers
`{"completed_settlement_ids": [42, 43]}`; `reopen` takes each back.

### `POST /api/v1/monthly_reports/:id/schedule_settlement_emails`

Mails every `completed` or `paid` settlement of the report that wasn't mailed
yet and whose client has an email address. Answers `{"scheduled_emails": 2}`. A
sent mail can't be taken back; a repeated call mails nobody twice.

### `GET /api/v1/settlements`

Lists settlements, newest first, each with its positions.

Query parameters: `client_id`, `monthly_report_id`, `state`
(`draft` | `completed` | `paid`).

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
    "failed_email": null,
    "emailable": false,
    "reopenable": false,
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

`price_in_cents` on the settlement is the sum of its positions. `failed_email` is
`{"error": "…", "message": "…"}` when delivering the mail failed. `emailable` and
`reopenable` say whether `send_email` and `reopen` would be accepted now.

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

```json
{
  "settlement": {
    "client_id": 1,
    "monthly_report_id": 4,
    "generated_at": "2026-01-31",
    "positions": [
      { "drink_id": 7, "amount": 3 },
      { "drink_id": 9, "amount": 1 }
    ]
  }
}
```

`201 Created` with the settlement (same shape as `GET`). The settlement starts
in state `draft`. Creation is atomic: if one position is invalid, nothing is
created and the response is `422`.

### `PATCH /api/v1/settlements/:id`

Updates `client_id`, `monthly_report_id`, `generated_at` or `paid_at`. Positions
are managed through their own endpoints.

```json
{"settlement": {"generated_at": "2026-02-28"}}
```

`200 OK` with the updated settlement.

Only a `draft` settlement accepts changes to `client_id`, `monthly_report_id` or
`generated_at`. On a `completed` or `paid` settlement the response is `422` /
`validation_failed`, e.g.
`"message": "Generated at can no longer be changed once the settlement is completed"`.

Note: changing `generated_at` does **not** re-price existing positions. A
position is priced whenever it is saved, so send each one's `amount` again, even
unchanged, through `PATCH /api/v1/settlement_positions/:id` if the pricing date
matters.

### `DELETE /api/v1/settlements/:id`

`204 No Content`. Deletes a `draft` with its positions; any other settlement is
refused with `422` / `validation_failed`. It can't be undone.

### Positions of a completed settlement

Positions can only be added, updated or deleted while the settlement is a
`draft`. On a `completed` or `paid` settlement, all three position endpoints
below return `422` / `validation_failed` with
`"message": "Settlement is completed, its positions can no longer be changed"`.

### `POST /api/v1/settlements/:id/positions`

Adds a position. The price is derived from the drink price valid at the
settlement's `generated_at`.

```json
{"position": {"drink_id": 7, "amount": 3}}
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

### `PATCH /api/v1/settlement_positions/:id`

Updates `drink_id` and/or `amount`, by the position's own id. Saving it re-prices
it from the drink price valid at the settlement's `generated_at`.

### `DELETE /api/v1/settlement_positions/:id`

`204 No Content`. It can't be undone.

### `POST /api/v1/settlements/:id/complete`

Moves the settlement from `draft` to `completed` and stamps `completed_at`.
Completed settlements are what the client's outstanding balance is computed
from.

`200 OK` with the settlement. Calling it on a settlement that is not `draft`
returns `422` / `invalid_transition`.

### `POST /api/v1/settlements/:id/reopen`

Moves a `completed` settlement back to `draft` and clears `completed_at`, so a
mistake can be fixed. Completing it again stamps a fresh `completed_at`.

`200 OK` with the settlement. It is refused with `422` / `invalid_transition`
once the client has seen or paid the amount:

- paid: `"Event 'reopen' cannot transition from 'paid'."`
- email sent: `"Event 'reopen' cannot transition from 'completed'. Failed callback(s): [:email_not_sent?]."`

A `draft` settlement is refused the same way (`… from 'draft'.`).

### `POST /api/v1/settlements/:id/send_email`

Enqueues the settlement email to the client and stamps `email_sent_at`.
Delivery happens in the background (Solid Queue), so a `200` means "queued",
not "in the inbox".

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

### `POST /api/v1/settlements/:id/retry_email`

Runs a failed mail again (`failed_email` in the settlement); it still counts as
the one send. `200 OK` with the settlement, `422` / `no_failed_email` when there
is nothing to retry.

## The typical workflow

```bash
# 1. Who can be settled, and against which report?
bin/kiosk-api clients --active
bin/kiosk-api monthly-reports --state draft
bin/kiosk-api drinks

# 2. Create the settlement including its positions
bin/kiosk-api create-settlement --json - <<'JSON'
{"settlement": {"client_id": 1, "monthly_report_id": 4, "generated_at": "2026-01-31",
                "positions": [{"drink_id": 7, "amount": 3}]}}
JSON

# 3. Correct it if needed
bin/kiosk-api add-position 42 --json - <<<'{"position": {"drink_id": 9, "amount": 1}}'

# 4. Complete it
bin/kiosk-api complete 42

# 5. Mail it to the client
bin/kiosk-api send-email 42 --confirm

# 6. Once every settlement of that month exists, mark the report as completed
bin/kiosk-api complete-report 4

# 7. When the client has paid
bin/kiosk-api create-payment 1 --confirm --json - <<<'{"payment": {"amount_in_cents": 360}}'
```
