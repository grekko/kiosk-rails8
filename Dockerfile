# syntax=docker/dockerfile:1
# check=error=true

# Production image for the NAS (blueprint rails-nas-app). Dev runs on the Mac with bin/dev.

# script/build passes RUBY_VERSION from .ruby-version; this default only serves a bare `docker build`.
# A default must stay: check=error=true refuses an empty one (InvalidDefaultArgInFrom).
ARG RUBY_VERSION=4.1.0
FROM docker.io/library/ruby:$RUBY_VERSION-slim AS base

WORKDIR /rails

# Add app-specific runtime packages to this line (e.g. poppler-utils, libvips)
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    apt-get update -qq && \
    apt-get install --no-install-recommends -y curl libjemalloc2 libvips sqlite3 tzdata && \
    ln -s /usr/lib/$(uname -m)-linux-gnu/libjemalloc.so.2 /usr/local/lib/libjemalloc.so

ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development" \
    LD_PRELOAD="/usr/local/lib/libjemalloc.so"

FROM base AS build

RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libssl-dev libyaml-dev pkg-config

COPY Gemfile Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    # -j 1 avoids a QEMU bug when cross-building on Apple Silicon: https://github.com/rails/bootsnap/issues/495
    bundle exec bootsnap precompile -j 1 --gemfile

COPY . .
RUN bundle exec bootsnap precompile -j 1 app/ lib/
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile

FROM base

# In the final stage so a new SHA doesn't invalidate the apt/bundle layers
ARG GIT_SHA=
ENV GIT_SHA=${GIT_SHA}

RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash
USER 1000:1000

COPY --chown=rails:rails --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --chown=rails:rails --from=build /rails /rails

ENTRYPOINT ["/rails/bin/docker-entrypoint"]

# Non-root can't bind :80, so Thruster listens on 3001 and proxies to Puma on 3002
EXPOSE 3001
# LOG_REQUESTS=false: Thruster would log every URL with its raw query string, past filter_parameters
ENV HTTP_PORT=3001 TARGET_PORT=3002 LOG_REQUESTS=false
CMD ["./bin/thrust", "./bin/rails", "server"]
