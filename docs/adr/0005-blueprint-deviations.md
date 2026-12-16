# Deviations from the rails-nas-app Blueprint

Status: accepted, 2026-12-16

Kiosk was retrofitted to the Blueprint on 2026-12-16. Where it still differs:

- **Names on the NAS.** The repo is `grekko/kiosk-rails8` and the data folder `/volume1/docker/grekko.kiosk-rails8`, not `kiosk`. Renaming either moves the SQLite files and the backup paths for no gain; the image, the grekko/dsm folder, the stack (`gitops-kiosk`) and, once the stack change is deployed, the container (`kiosk`) carry the Blueprint's name.
- **Rate limits count in the file store.** Production sets no `cache_store`, so Rails' default file store under `tmp/cache` holds the login and API counters (Blueprint `api.md`, rule 5, wants solid_cache). One Puma process serves every request, so the counts are right; a container restart resets them.
- **Depfu updates the gems**, not Dependabot version updates: `.github/dependabot.yml` has only the Blueprint's weekly grouped Actions block. Depfu already opens Kiosk's gem PRs, security ones included; two bots would open each bump twice. Dependabot security updates are on as well.
- **Sentry** keeps its own initializer for now (Handoff #1792 brings it to the Blueprint's); only the DSN moved into the credentials and the release to `GIT_SHA`.

Deploys run from the Mac with `bin/deploy`, as the Blueprint has it; this supersedes ADR 0002.
