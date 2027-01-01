#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/dist/Hematite.app"
binary="$app/Contents/MacOS/Hematite"
[[ -x "$binary" ]] || { echo 'Build Hematite first.' >&2; exit 1; }
codesign --verify --strict "$app"
link_hematite() {
  local src="$1" dst="$2"
  if [[ -L "$dst" && "$(readlink "$dst")" == "$src" ]]; then return; fi
  if [[ -e "$dst" || -L "$dst" ]]; then
    printf 'Refusing to overwrite %s\n' "$dst" >&2
    exit 1
  fi
  mkdir -p "$(dirname "$dst")"
  ln -s "$src" "$dst"
}
# Existing workspaces can contain absolute paths into the old profile.
# Keep those paths working without copying or changing any vault files.
support="$HOME/Library/Application Support"
if [[ -d "$support/Spicule" && ! -e "$support/Hematite" && ! -L "$support/Hematite" ]]; then
  ln -s Spicule "$support/Hematite"
fi
link_hematite "$binary" "$HOME/.local/bin/hematite"
link_hematite "$app" "$HOME/Applications/Hematite.app"
printf 'Linked Hematite and its CLI to %s\n' "$app"
