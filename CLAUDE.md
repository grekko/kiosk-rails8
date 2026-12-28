# Kiosk

Built from blueprint rails-nas-app; deviations are recorded in docs/adr/.

## API requests

- An API request that names no target means production. Make it with `bin/kiosk-api` (also from a worktree; `--help` lists the commands, `docs/api.md` the endpoints), not with `curl` or `bin/rails runner`. Reading is free; confirm with the user before any command that writes. A command marked CAN'T BE UNDONE needs `--confirm` too: add it only when they asked for exactly that step. Use a local server only when asked, or to try something out: set both `KIOSK_API_URL=http://localhost:3050` and `KIOSK_API_TOKEN`.
- The API keeps up with the web UI: every operation the web UI offers, reading or writing, is also in the JSON API and in `bin/kiosk-api`, in the same change, through the same model method. An exception is named with its reason in ADR 0006 and in `test/integration/api_parity_test.rb`, which fails on a web route without either. The test sees routes only: compare a new field, filter or button on an existing route by hand.
