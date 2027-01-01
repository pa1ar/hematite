#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$PWD/.toolchain/0.0.28:$PATH"
HEMATITE_TEST=$(mktemp -d /tmp/hematite-test-XXXXXX)
export HEMATITE_TEST
trap 'rm -rf "$HEMATITE_TEST"' EXIT
export HEMATITE_HOME="$HEMATITE_TEST/Default"
unset HEMATITE_VAULT HEMATITE_SHOT
bash build.sh
(cd engine && blood test --release --timeout 20)
test "$(cat "$HEMATITE_TEST/Notes/Beta.md")" = External
test -s "$HEMATITE_TEST/Notes/Recovery.md"
python3 -B tests/workspace.py
node sync/test.mjs & api=$!
python3 -B tests/sync.py
python3 -B tests/encryption.py
wait "$api"
