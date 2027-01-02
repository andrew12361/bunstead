#!/bin/sh
set -eu

DATA_DIR="${SPACESTEAD_DATA_DIR:-${BUNSTEAD_DATA_DIR:-/data}}"
# The Elixir release generates sys.config/vm.args under RELEASE_TMP. The
# image default (/tmp/spacestead-release) is used because the release's own
# default, /app/tmp, is owned by the image user (1000:1000) and is not
# writable when running as Unraid's 99:100.
RELEASE_TMP="${RELEASE_TMP:-/tmp/spacestead-release}"
export RELEASE_TMP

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

# A non-numeric PUID/PGID (typo in the template) would make setpriv fail
# with a cryptic error; fall back to the image default with a warning.
case "$PUID" in
  *[!0-9]* | "")
    echo "WARNING: PUID='$PUID' is not numeric; using 1000" >&2
    PUID=1000
    ;;
esac
case "$PGID" in
  *[!0-9]* | "")
    echo "WARNING: PGID='$PGID' is not numeric; using 1000" >&2
    PGID=1000
    ;;
esac

# HOME is baked as /data; if the data dir was moved (e.g. legacy
# BUNSTEAD_DATA_DIR), point HOME at the real, writable data dir.
if [ "${HOME:-}" = "/data" ] && [ "$DATA_DIR" != "/data" ]; then
  HOME="$DATA_DIR"
  export HOME
fi

# Create the data layout. Failure here (read-only or odd filesystems) is a
# warning, not fatal: the app may still boot if the dirs already exist with
# usable permissions, and its own error will be clearer than ours.
mkdir -p "$DATA_DIR/control" "$DATA_DIR/spaces" "$DATA_DIR/apps" 2>/dev/null ||
  echo "WARNING: could not create data directories under $DATA_DIR" >&2

if [ "$(id -u)" = "0" ]; then
  # RELEASE_TMP holds the generated release config, which contains
  # SECRET_KEY_BASE: create it owned by the runtime user, mode 0700.
  # /app itself is deliberately not chowned: the release only reads it,
  # and recursively chowning it every boot is slow and would make the
  # shipped code writable by the app user.
  mkdir -p "$RELEASE_TMP" 2>/dev/null || true
  # Recursive: stale generated config from a previous PUID must be
  # overwritable too. This directory is tiny, so it stays cheap.
  chown -R "$PUID:$PGID" "$RELEASE_TMP" 2>/dev/null ||
    echo "WARNING: could not chown $RELEASE_TMP to $PUID:$PGID" >&2
  chmod 700 "$RELEASE_TMP" 2>/dev/null || true

  # Recursively chowning all of /data on every boot is slow once app
  # versions accumulate, and fatal on filesystems that reject chown
  # (NFS root-squash, some FUSE mounts). Only do it when ownership
  # actually mismatches, checking the top level and the main subdirs
  # (a root-restored backup usually shows up there), and tolerate
  # failure with a loud warning instead of refusing to boot.
  needs_chown=0
  for dir in "$DATA_DIR" "$DATA_DIR/control" "$DATA_DIR/spaces" "$DATA_DIR/apps"; do
    if [ -d "$dir" ]; then
      dir_uid="$(stat -c %u "$dir" 2>/dev/null || echo "$PUID")"
      dir_gid="$(stat -c %g "$dir" 2>/dev/null || echo "$PGID")"
      if [ "$dir_uid" != "$PUID" ] || [ "$dir_gid" != "$PGID" ]; then
        needs_chown=1
      fi
    fi
  done
  if [ "$needs_chown" = "1" ]; then
    echo "Fixing ownership of $DATA_DIR to $PUID:$PGID (first boot or PUID/PGID change)..."
    chown -R "$PUID:$PGID" "$DATA_DIR" ||
      echo "WARNING: chown -R $PUID:$PGID $DATA_DIR failed; continuing — the app may fail to write its data" >&2
  fi

  exec setpriv --reuid="$PUID" --regid="$PGID" --clear-groups \
    --inh-caps=-all -- "$@"
fi

# Already non-root (e.g. docker run --user 99:100): /tmp is world-writable,
# so RELEASE_TMP can still be created; keep it private to this user.
mkdir -p "$RELEASE_TMP" 2>/dev/null || true
chmod 700 "$RELEASE_TMP" 2>/dev/null || true
exec "$@"
