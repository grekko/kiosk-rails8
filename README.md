# Kiosk

Tracks Drinks, Orders, Clients and Monthly Reports, Settlements and Payments.

# Development

Local settings (`RAILS_MAX_THREADS`, `WEB_CONCURRENCY`) live in the git-ignored `.envrc`, which direnv loads automatically.

Every secret (Postmark token, Sentry DSN, API token, login users) lives in `config/credentials.yml.enc`; production gets only `RAILS_MASTER_KEY` from its stack env.

In development, mail is written to `tmp/mails/` instead of being sent, and Sentry reports only from production.

## Run locally

```bash
bin/setup   # first time: install deps, prepare DB (a new development DB gets made-up example data from db/seeds.rb)
bin/dev     # start the server (Puma) at http://localhost:3050
```

`bin/dev` loads `.env`, runs `bin/rails db:prepare` and execs `bin/rails server`. Set the port via `PORT` in `.env` (defaults to `3050`).

The example data goes only into a development database without Drinks. If the server was started before `db:prepare`, the database isn't new any more, so `db:prepare` skips the seeds: run `bin/rails db:seed`.

The admin UI asks for a login in every environment (ADR 0003). Users come from `seed_users` in the credentials, created by `bin/rails db:seed`; without the master key, add one with `SEED_USERS="me@example.com:secret" bin/rails db:seed`.

## Copy the live database

`script/sync` copies production's data to this Mac, by hand and never automatically. It snapshots the database on the NAS first (SQLite's `.backup`, so entries still in the `-wal` file are included), downloads the snapshot and the uploaded files, and only then replaces `storage/development.sqlite3` and deletes its old `-wal` and `-shm` files. Production's cache, queue and cable databases stay behind. If the snapshot or download fails, the development database stays as it was; the snapshot on the NAS is removed either way. Restart a running development server afterwards: it keeps the old database open. The test is `test/scripts/sync_test.rb`.

## JSON API

Clients and the settlement workflow (create, update, complete, mail) are also available as an internal JSON API under `/api/v1`, authenticated with a bearer token from the Rails credentials (`internal_api.token`).

Call it from this repo with `KioskApi::Client` or the `script/api` CLI, both of which take the token from the Keychain item `kiosk-api-token` (or `API_TOKEN`) and the optional `KIOSK_API_URL` from `.env`:

```bash
script/api clients --active
script/api create-settlement --client-id 1 --monthly-report-id 4 --generated-at 2026-01-31 --positions 7:3
script/api complete 42 && script/api send-email 42
```

See [docs/api.md](docs/api.md).


## How to Deploy

`bin/deploy` on the Mac, with `grekko.dsm` checked out as a sibling directory: it waits for CI on `HEAD` to pass, builds and pushes `kiosk:<sha>` to the NAS registry (`script/build`) unless it is there already, pins `KIOSK_TAG` in `grekko.dsm/portainer-stacks/kiosk/.env` and pushes it. Portainer redeploys within a minute. The Command Center's deploy command runs it after each merge.

The stack pins an immutable SHA tag because Portainer CE can't force a re-pull of `:latest` (ADR 0001).

### Rollback

Change `KIOSK_TAG` in `grekko.dsm/portainer-stacks/kiosk/.env` back to the previous SHA, commit, push. That only works while the registry still has the tag (its cleanup keeps the newest 3); how to check, and how to rebuild an older one, is in [docs/deploy.md](docs/deploy.md#rollback).

See [docs/deploy.md](docs/deploy.md) for the details.
