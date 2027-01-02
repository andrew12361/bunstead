# syntax=docker/dockerfile:1
#
# Spacestead image (Stage 3 runtime): one container containing
#   - the Elixir/Phoenix control-plane release (apps/control)
#   - the Bun runtime plus the app SDK, runner, and hello-dashboard example
#     (packages/*, examples/*) under /opt/spacestead
# Persistent state lives under /data (mount Unraid appdata there).
#
# Toolchain pins:
#   Elixir 1.20.5, Bun 1.4.4.
#   OTP: local development uses 29.2.1, but no hexpm/elixir image tag for
#   OTP 29.2.1 was verified when this file was written; the nearest verified
#   published tag is OTP 29.1.3 on Debian trixie. Override OTP_VERSION /
#   DEBIAN_VERSION once a 29.2.1 tag is confirmed on Docker Hub:
#     docker build --build-arg OTP_VERSION=29.2.1 \
#                  --build-arg DEBIAN_VERSION=trixie-<date>-slim .
ARG ELIXIR_VERSION=1.20.5
ARG OTP_VERSION=29.1.3
ARG DEBIAN_VERSION=trixie-20261123-slim
ARG BUN_VERSION=1.4.4
ARG BUILDER_IMAGE="docker.io/hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-debian-${DEBIAN_VERSION}"
ARG BUN_IMAGE="docker.io/oven/bun:${BUN_VERSION}-slim"
ARG RUNNER_IMAGE="docker.io/debian:${DEBIAN_VERSION}"

# ---------------------------------------------------------------------------
# Stage 1: build the Bun packages (SDK, runner, example dashboard)
# ---------------------------------------------------------------------------
FROM ${BUN_IMAGE} AS bun-builder
WORKDIR /build

# Copy the whole TS tree so the relative file: dependencies between
# packages/app-sdk, packages/runner, and examples/hello-dashboard resolve.
COPY packages ./packages
COPY examples ./examples

# Install and build each package. node_modules is kept: the runner and
# example bundles treat zod as external, so it must ship in the image.
RUN set -eux; \
    for dir in packages/app-sdk packages/runner examples/hello-dashboard examples/household-dashboard examples/kanban-board examples/habit-tracker examples/expense-tracker examples/homelab-monitor; do \
      cd "/build/${dir}"; \
      bun install --frozen-lockfile; \
      bun run build; \
    done; \
    bun --version

# ---------------------------------------------------------------------------
# Stage 2: build the Phoenix release
# ---------------------------------------------------------------------------
FROM ${BUILDER_IMAGE} AS elixir-builder

# git: heroicons/daisyui are GitHub deps. build-essential: ecto_sqlite3's
# exqlite NIF compiles C code.
RUN apt-get update -y \
 && apt-get install -y --no-install-recommends build-essential git ca-certificates \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app/control
RUN mix local.hex --force && mix local.rebar --force

ENV MIX_ENV=prod

# Fetch and compile dependencies first for layer caching.
COPY apps/control/mix.exs apps/control/mix.lock ./
RUN mix deps.get --only prod
RUN mkdir -p config
COPY apps/control/config/config.exs apps/control/config/prod.exs config/
RUN mix deps.compile

COPY apps/control/priv priv
COPY apps/control/lib lib
COPY apps/control/assets assets

# NOTE: there is deliberately no apps/control/rel/ yet. If one is added
# (rel/env.sh.eex, rel/vm.args.eex, rel/overlays/), it must be COPYed here
# before `mix release` or it will silently not ship in the image:
#   COPY apps/control/rel rel

# Compile, build+digest assets, then assemble the release.
RUN mix compile
RUN mix assets.deploy
COPY apps/control/config/runtime.exs config/
RUN mix release

# ---------------------------------------------------------------------------
# Stage 3: runtime
# ---------------------------------------------------------------------------
FROM ${RUNNER_IMAGE} AS runtime

# procps provides /usr/bin/kill: Debian slim's util-linux is built with
# --disable-kill, and the runtime shells out to `kill -TERM <pid>` to stop
# Bun workers. Without it worker shutdown/validation cleanup fails.
# util-linux provides setpriv for the entrypoint's privilege drop.
RUN apt-get update -y \
 && apt-get install -y --no-install-recommends \
      libstdc++6 openssl libncurses6 locales ca-certificates util-linux procps \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/* \
 && sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen \
 && locale-gen

ENV LANG=en_US.UTF-8 \
    LANGUAGE=en_US:en \
    LC_ALL=en_US.UTF-8 \
    MIX_ENV=prod \
    PHX_SERVER=true \
    PORT=4000 \
    # The release script writes generated sys.config/vm.args under
    # RELEASE_TMP (default: /app/tmp, owned by the image's 1000:1000 user).
    # Under Unraid's PUID/PGID 99:100 that directory is not writable and the
    # release fails to boot, so point it at a tmp dir the entrypoint
    # creates and chowns to PUID:PGID on every start. It holds the
    # generated config (including SECRET_KEY_BASE), hence mode 0700 there.
    RELEASE_TMP=/tmp/spacestead-release \
    HOME=/data
# DATABASE_PATH and the SPACESTEAD_* path variables (DATA_DIR, HOME,
# TEMPLATE_DIR, RUNNER_PATH, SDK_DIR, BUN_PATH) are intentionally NOT baked
# in: the code defaults already match this image layout (/data,
# /opt/spacestead, bun on PATH — see runtime/paths.ex and config/runtime.exs),
# and baking SPACESTEAD_* values would shadow a user's legacy BUNSTEAD_*
# customizations, since SPACESTEAD_* wins when both are set.

# Default non-root runtime identity. The entrypoint starts as root only to
# fix /data ownership for PUID/PGID (Unraid template defaults to 99:100),
# then drops privileges before starting the app.
RUN groupadd --gid 1000 spacestead \
 && useradd --uid 1000 --gid spacestead --home-dir /data --shell /usr/sbin/nologin spacestead \
 && mkdir -p /data /app \
 && chown spacestead:spacestead /data /app

WORKDIR /app

# Phoenix release.
COPY --from=elixir-builder --chown=spacestead:spacestead \
     /app/control/_build/prod/rel/spacestead ./

# Bun runtime binary (glibc build; matches the Debian trixie base).
COPY --from=bun-builder /usr/local/bin/bun /usr/local/bin/bun

# SDK, runner, and example app (source + node_modules + dist), preserving
# the relative layout their file: dependencies expect.
COPY --from=bun-builder --chown=spacestead:spacestead /build/packages /opt/spacestead/packages
COPY --from=bun-builder --chown=spacestead:spacestead /build/examples /opt/spacestead/examples

# Compatibility for pre-rename installs: existing app versions under
# /data may hold absolute node_modules symlinks into /opt/bunstead and
# import the SDK as @bunstead/app-sdk. Keep both resolving.
RUN ln -s /opt/spacestead /opt/bunstead \
 && mkdir -p /opt/spacestead/examples/hello-dashboard/node_modules/@bunstead \
 && ln -s /opt/spacestead/packages/app-sdk \
      /opt/spacestead/examples/hello-dashboard/node_modules/@bunstead/app-sdk

COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

EXPOSE 4000
VOLUME ["/data"]

# /health is served by the Phoenix control plane. Bun's fetch avoids
# shipping curl/wget just for the healthcheck.
HEALTHCHECK --interval=30s --timeout=5s --start-period=120s --retries=3 \
  CMD bun -e "const r = await fetch('http://127.0.0.1:' + (process.env.PORT || 4000) + '/health'); process.exit(r.ok ? 0 : 1)"

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
CMD ["/app/bin/spacestead", "start"]
