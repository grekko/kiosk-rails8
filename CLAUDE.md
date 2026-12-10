# Kiosk

## API requests

An API request that names no target means production. Make it with `script/api` (see `docs/api.md`), which defaults to `https://kiosk.grekko.de`, not with `curl` or `bin/rails runner`. Use a local server only when asked, via `KIOSK_API_URL=http://localhost:3050`. Confirm with the user before any command that writes.
