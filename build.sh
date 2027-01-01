#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$PWD/.toolchain/0.0.28:$PATH"
mkdir -p dist
stage=$(mktemp -d "$PWD/dist/.stage-XXXXXX")
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Hematite.app"
app="$bundle/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
(
  cd engine
  blood check
  blood lint
  blood build --release -o "$app/MacOS/Hematite"
)
cp -R Fieldwork "$app/Resources/"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Hematite</string>
<key>CFBundleIdentifier</key><string>io.1ar.hematite</string>
<key>CFBundleName</key><string>Hematite</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>2</string>
<key>CFBundleShortVersionString</key><string>0.2.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
plutil -lint "$app/Info.plist"
codesign --force -s - "$bundle"
codesign --verify --strict "$bundle"
if [[ -d dist/Hematite.app ]]; then mv dist/Hematite.app "$stage/previous.app"; fi
if ! mv "$bundle" dist/Hematite.app; then
  if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" dist/Hematite.app; fi
  exit 1
fi
printf 'Built %s/dist/Hematite.app\n' "$PWD"
