# Spacestead control plane

Phoenix application for Spacestead's Elixir control plane. Stage 2 adds
first-run admin setup, invite-only accounts, revocable sessions, per-user
spaces, an app registry, admin people/invites, `/health`, and boot-time
control-database backup before release migrations.

The AI builder, Bun worker supervision, the action gateway, and scheduling
are later stages. See the repository root `docs/roadmap.md`.

## Development

Requirements: Elixir 1.20.x, Erlang/OTP 29.x, and Bun 1.4.x for the
TypeScript packages elsewhere in the repository.

```bash
mix setup
mix phx.server
```

Then visit <http://localhost:4000> and <http://localhost:4000/health>.

## Tests

```bash
mix test
mix format --check-formatted
```

## Production environment

| Variable | Default | Purpose |
| --- | --- | --- |
| `SECRET_KEY_BASE` | required | Phoenix session/signing secret; keep stable across upgrades |
| `SPACESTEAD_DATA_DIR` | `/data` | Persistent data root inside the container |
| `DATABASE_PATH` | `$SPACESTEAD_DATA_DIR/control/spacestead.db` | Control-plane SQLite database |
| `PORT` | `4000` | HTTP listen port |
| `PHX_HOST` | `localhost` | Host used when generating URLs |
| `PHX_SCHEME` | `http` | Scheme used when generating URLs |
| `PHX_URL_PORT` | `PORT` | External port used when generating URLs |
| `POOL_SIZE` | `5` | SQLite connection pool size |

The production image is built from the repository root `Dockerfile`, not from
this directory alone, because the final image also contains Bun and the app
runner/SDK packages.
