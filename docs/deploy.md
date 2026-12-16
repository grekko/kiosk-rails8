# Deploy

Kiosk follows the rails-nas-app Blueprint (ADR 0005): the image is built on the Mac, pushed to the private registry on the NAS at `diskstation.tail9a6aa.ts.net:5005`, and pulled by the Portainer stack `gitops-kiosk`, which lives as code in [`grekko.dsm/portainer-stacks/kiosk`](../../grekko.dsm/portainer-stacks/kiosk). Portainer polls that repo every minute.

## `bin/deploy`

Run on the Mac, from a clean checkout of `main`, with `grekko.dsm` on `main` as a sibling directory. It

1. reads `HEAD` once: that sha is the one built and pinned, even if `HEAD` moves meanwhile,
2. waits for the newest `ci.yml` run on that commit and refuses one that did not succeed (`DEPLOY_IGNORE_CI=1` skips the gate),
3. builds and pushes `kiosk:<sha>` and `kiosk:latest` with `script/build` unless the registry has the tag already,
4. pins `KIOSK_TAG=<sha>` in `grekko.dsm/portainer-stacks/kiosk/.env` under a lock shared by every app's deploy, and pushes it; a newer pin is never replaced by an older sha.

`script/build` builds from a `git archive` of the commit, not the working tree, for `linux/amd64`, with `RUBY_VERSION` from `.ruby-version`, `GIT_SHA` (Sentry's release and the deploy mail's subject) and the label `org.opencontainers.image.source`, which `nas-status kiosk` compares with `main`.

A deploy is done when `~/.claude/skills/rails-nas-app/nas-status kiosk` exits 0.

## Why immutable SHA tags

Portainer CE has no "re-pull image" toggle, so a changed `:latest` would never be pulled. Each build is tagged with its short SHA, and changing the pin is the deploy (ADR 0001). `:latest` is only a convenience pointer for ad-hoc `docker run`.

## Rollback

Set `KIOSK_TAG` back to the prior SHA in `grekko.dsm/portainer-stacks/kiosk/.env`, commit, push. Portainer redeploys on its next poll. No rebuild: old tags stay in the registry. Deploying `main` again undoes a rollback.

## Secrets

Every secret lives in `config/credentials.yml.enc`. The stack env holds only `RAILS_MASTER_KEY` (value in 1Password "Portainer").

## Cleanup

The registry accumulates tags. Prune old SHA tags from time to time, keeping the one the stack pins.
