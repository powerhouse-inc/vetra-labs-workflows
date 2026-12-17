#!/bin/sh
# Starts the cli host: the Switchboard and the Connect that proxies it.
set -eu

# The Switchboard takes its database from PH_SWITCHBOARD_DATABASE_URL. Without
# it, it would quietly keep its documents in a file beside the app: refuse.
if [ -z "${PH_SWITCHBOARD_DATABASE_URL:-}" ]; then
  echo "[env-host] PH_SWITCHBOARD_DATABASE_URL is not set (postgres://user:password@host:5432/db)." >&2
  exit 64
fi

# Run records (pids) on the kept volume are from a container that is gone: a
# stale record makes `ph run` refuse to start after every restart.
rm -rf "${PH_USER_DATA_DIR:-/data}/.ph/run"

# Connect's server answers only the names it is told of. The environment's own
# name is the one in PUBLIC_URL; an explicit value wins.
if [ -n "${PUBLIC_URL:-}" ] && [ -z "${__VITE_ADDITIONAL_SERVER_ALLOWED_HOSTS:-}" ]; then
  __VITE_ADDITIONAL_SERVER_ALLOWED_HOSTS=$(printf '%s' "$PUBLIC_URL" | sed -E 's#^[a-zA-Z]+://##; s#[:/].*$##')
  export __VITE_ADDITIONAL_SERVER_ALLOWED_HOSTS
fi

# The compound accepts the members' options (--connect-port, not --cli-connect-port):
# Connect listens on 0.0.0.0:6540, the port the environment chart probes
# (it binds 127.0.0.1 only otherwise, out of reach of the probe and the ingress).
exec node_modules/.bin/ph-cli run cli serve --connect-port 6540 --host 0.0.0.0
