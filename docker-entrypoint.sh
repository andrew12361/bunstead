#!/bin/sh
set -eu

DATA_DIR="${SPACESTEAD_DATA_DIR:-${BUNSTEAD_DATA_DIR:-/data}}"
mkdir -p "$DATA_DIR" 2>/dev/null || true

# If PUID/PGID are not set, adopt the existing /data owner's IDs when it is
# non-root (Unraid appdata is typically nobody:users, 99:100). Fresh Docker
# volumes are root-owned, so those fall back to the image default 1000:1000.
if [ -z "${PUID:-}" ]; then
  owner_uid="$(stat -c %u "$DATA_DIR" 2>/dev/null || echo 0)"
  if [ "$owner_uid" != "0" ]; then PUID="$owner_uid"; else PUID=1000; fi
fi
if [ -z "${PGID:-}" ]; then
  owner_gid="$(stat -c %g "$DATA_DIR" 2>/dev/null || echo 0)"
  if [ "$owner_gid" != "0" ]; then PGID="$owner_gid"; else PGID=1000; fi
fi

if [ "$(id -u)" = "0" ]; then
  mkdir -p "$DATA_DIR/control" "$DATA_DIR/spaces" "$DATA_DIR/apps"
  chown -R "$PUID:$PGID" "$DATA_DIR"
  exec setpriv --reuid="$PUID" --regid="$PGID" --clear-groups \
    --inh-caps=-all -- "$@"
fi

mkdir -p "$DATA_DIR/control" "$DATA_DIR/spaces" "$DATA_DIR/apps"
exec "$@"
