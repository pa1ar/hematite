#!/bin/bash
# Install the tested Apple silicon toolchain inside this checkout.
set -euo pipefail
cd "$(dirname "$0")/.."
version=0.0.28
archive="blood-$version-macos-arm64.tar.gz"
digest=67037f4b13d6e8eacfd9f320dac2a02f9f6fe393263bed06d02ba281db2d9ee1
dest=".toolchain/$version"
if [[ "$(uname -sm)" != "Darwin arm64" ]]; then
  echo "Hematite needs an Apple silicon Mac." >&2
  exit 1
fi
if [[ -x "$dest/blood" && -d "$dest/std-store" ]]; then
  exec "$dest/blood" --version
fi
if [[ -e "$dest" || -L "$dest" ]]; then
  echo "Incomplete toolchain at $dest. Move it aside before installing." >&2
  exit 1
fi
mkdir -p .toolchain
stage=$(mktemp -d .toolchain/.install-XXXXXX)
trap 'rm -rf "$stage"' EXIT
curl -fsSL --retry 3 "https://github.com/anomalyco/blood/releases/download/v$version/$archive" -o "$stage/$archive"
printf '%s  %s\n' "$digest" "$stage/$archive" | shasum -a 256 -c -
mkdir "$stage/sdk"
tar -xzf "$stage/$archive" -C "$stage/sdk"
"$stage/sdk/blood" --version
mv "$stage/sdk" "$dest"
