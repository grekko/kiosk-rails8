# The API covers the whole web UI, for Claude

Status: accepted, 2026-12-29, from the Blueprint rails-nas-app (`reference/api.md`; Main Operator, 2026-12-23). Replaces the last "Kept" point of ADR 0004, "Scope stays the settlement workflow".

## Context

ADR 0004 kept Drinks, Orders, Payments, Clients and Settlement Prices in the browser until a Session needed them. On 2026-12-23 the Main Operator decided that every app gives Claude the same kind of API and command-line client, and that both cover everything the web UI does.

## Decision

- **Every operation of the web UI, reading or writing, has an endpoint under `/api/v1` behind the internal token, and a command in `bin/kiosk-api`.** A change that adds one to the web UI adds the endpoint and the command too, through the same model method.
- **`test/integration/api_parity_test.rb` holds the rule.** It sees routes only: a new field, filter or button on an existing route is compared by hand.
- **A step that can't be undone is marked `confirm: true`**: `create-payment`, `send-email`, `schedule-settlement-emails`, `retry-email`, `delete-settlement`, `delete-position`. The CLI refuses it without `--confirm`, which Claude adds only when the Main Operator asked for exactly that step.
- **Booking a Payment is one of them.** ADR 0004 kept it in the browser on purpose, because nothing in Kiosk takes a Payment back. It is now possible with `--confirm`. The endpoint takes an integer or an explicit `null` (everything), never a guess, and its answer names the Settlements it paid, since a repeated call pays the next ones.
- **`bin/kiosk-api` replaces `script/api` and `KioskApi::Client`.** Its engine, `lib/api_cli.rb`, is the Blueprint's file, unchanged, so a fix made there reaches Kiosk.

**Exceptions**

| Web action | Why it has no endpoint |
| --- | --- |
| `sessions#new`, `sessions#create`, `sessions#destroy` | signing in and out: no operation on Kiosk's data |
| `external/client#show`, `external/monthly_reports#show` | the Client's own pages, reached through a private link; not operations of the owner |
| `external/settlement_tracking#show` | the link in the Settlement Email: it records that the Client opened it, so a call from here would record a visit that never happened |

**Left out of an answer**

- A Client's `access_uuid`: it opens the Client Page without a login, so it is as good as a key. The API answers a Client's name, email, state and sums.
- An Order's invoice: the API answers its file name and takes a new file, but doesn't hand out the file: the change that added Orders was scoped to the name. The web UI shows the file; `report-image` is the pattern when a Session needs it.

## Consequences

- Whoever has the internal token can read and change everything in Kiosk, Payments included, from the internet, until the token is rotated.
- A position is addressed by its own id (`/settlement_positions/:id`), because a command takes one argument.
- Uploads are flat multipart fields and lose their own file name.
