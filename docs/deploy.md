# Deploy

Kiosk follows the rails-nas-app Blueprint (ADR 0005): the image is built on the Mac, pushed to the private registry on the NAS at `diskstation.tail9a6aa.ts.net:5005`, and pulled by the Portainer stack `gitops-kiosk`, which lives as code in [`grekko.dsm/portainer-stacks/kiosk`](../../grekko.dsm/portainer-stacks/kiosk). Portainer polls that repo every minute.

## `bin/deploy`

Both `bin/deploy` and `script/build` only name the app and start the Blueprint's scripts (`~/.claude/skills/rails-nas-app/bin/`); changes go there.

Run on the Mac, from a clean checkout of `main`, with `grekko.dsm` on `main` as a sibling directory. It

1. reads `HEAD` once: that sha is the one built and pinned, even if `HEAD` moves meanwhile,
2. waits for the newest `ci.yml` run on that commit and refuses one that did not succeed (`DEPLOY_IGNORE_CI=1` skips the gate). A `gh` that fails is waited for like a running CI, for up to 20 minutes, then refused. A commit with no CI run at all is still deployed after a minute, with a warning,
3. builds and pushes `kiosk:<sha>` and `kiosk:latest` with `script/build` unless the registry has the tag already; no answer from the registry within 15 seconds stops the deploy,
4. pins `KIOSK_TAG=<sha>` in `grekko.dsm/portainer-stacks/kiosk/.env` under a lock shared by every app's deploy, and pushes it; a newer pin is never replaced by an older sha.

`script/build` builds from a `git archive` of the commit, not the working tree, for `linux/amd64`, with `RUBY_VERSION` from `.ruby-version`, `GIT_SHA` (Sentry's release) and the label `org.opencontainers.image.source`, which `nas-status kiosk` compares with `main`.

`script/build --no-push` instead builds the working tree as `kiosk:local` on this Mac and pushes nothing.

A deploy is done when `~/.claude/skills/rails-nas-app/nas-status kiosk` exits 0.

## Why immutable SHA tags

Portainer CE has no "re-pull image" toggle, so a changed `:latest` would never be pulled. Each build is tagged with its short SHA, and changing the pin is the deploy (ADR 0001). `:latest` is only a convenience pointer for ad-hoc `docker run`.

## Rollback

A rollback without a rebuild only reaches the images still in the registry: its [cleanup](../../grekko.dsm/portainer-stacks/docker-registry/README.md#what-it-keeps) keeps the newest 3 by default, plus what `:latest` points at and what a container runs. Older tags may be gone.

1. Check that the tag is still there (the check `bin/deploy` makes; exit 0 means it exists). `<sha>` is the short SHA, as `git rev-parse --short` prints it: the full SHA answers "no such manifest" although the image exists. The store needs a login, and this check uses the one Docker saved on this Mac.

   ```sh
   docker manifest inspect diskstation.tail9a6aa.ts.net:5005/kiosk:<sha> >/dev/null && echo there
   ```

   If it prints "no basic auth credentials" instead of "no such manifest", this Mac has no login: run `portainer-stacks/docker-registry/set-login.sh mac` in `grekko.dsm`. `bin/deploy` hides that message, rebuilds the image and fails at the push with it. See [Login](../../grekko.dsm/portainer-stacks/docker-registry/README.md#login).

   To find an older SHA, read the pins' history: `git log -p -- portainer-stacks/kiosk/.env` in `grekko.dsm`.

2. If it is there: set `KIOSK_TAG` to that SHA in `grekko.dsm/portainer-stacks/kiosk/.env`, commit, push. Portainer redeploys on its next poll. `bin/deploy` can't do this: it never replaces a newer pin with an older sha.
3. If it is gone, rebuild it from its commit, with a clean checkout, then pin it as in step 2:

   ```sh
   DEPLOY_SHA=<sha> script/build
   ```

   `script/build` also pushes `:latest`, which then points at the old version.

Deploying `main` again undoes a rollback. Versions before `1fd06a4` can't run on the current stack any more (it no longer has their secrets and settings), so don't roll back past it.

## Secrets

Every secret lives in `config/credentials.yml.enc`. The stack env holds only `RAILS_MASTER_KEY` (value in 1Password "Portainer").

## Cleanup

The registry keeps every tag until someone runs the [cleanup](../../grekko.dsm/portainer-stacks/docker-registry/README.md#cleanup) in `grekko.dsm` by hand.
