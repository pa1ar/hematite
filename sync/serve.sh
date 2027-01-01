#!/bin/bash
# Run the sync service on this Mac. It listens on loopback only.
# Usage: bash sync/serve.sh [data-folder] [port]
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
data="${1:-$HOME/Library/Application Support/Hematite Sync}"
port="${2:-8791}"
umask 077
mkdir -p "$data"
if [[ ! -s "$data/token" ]]; then openssl rand -hex 32 | tr -d '\n' > "$data/token"; fi
printf 'SYNC_TOKEN=%s\n' "$(cat "$data/token")" > "$data/env"
echo "Serving http://127.0.0.1:$port from $data"
echo "The token is in $data/token"
cd "$here"
exec env WRANGLER_SEND_METRICS=false CI=1 wrangler dev --local --ip 127.0.0.1 --port "$port" \
  --persist-to "$data/storage" --env-file "$data/env" \
  --inspector-port 0 --log-level warn --show-interactive-dev-session=false
