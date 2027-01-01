#!/bin/bash
# Build the iPhone app. Usage: bash ios/build.sh [sim|test|phone|install]
#   sim      simulator app
#   test     unit tests and measurements, set SIMULATOR to a device id
#   phone    signed build for a physical iPhone
#   install  the signed build on the paired iPhone in PHONE
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-sim}"
export PATH="$PWD/.toolchain/0.0.28:$PATH"
core="$PWD/ios/build/core"
targets=(ios-sim-arm64)
case "$mode" in
  sim|test) ;;
  phone|install)
    : "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your Apple team ID}"
    : "${BUNDLE_ID:?Set BUNDLE_ID to a unique app identifier}"
    targets=(ios-arm64) ;;
  *) echo 'Choose sim, test, phone or install.' >&2; exit 1 ;;
esac
for target in "${targets[@]}"; do
  mkdir -p "$core/$target"
  (cd engine && blood build --release --emit staticlib --rt-prefix hematite_rt --target "$target" \
    --emit-header "$core/HematiteCore.h" -o "$core/$target/libHematiteCore.a")
done
printf 'module HematiteCore {\n  header "HematiteCore.h"\n  link "HematiteCore"\n  export *\n}\n' > "$core/module.modulemap"
(cd ios && xcodegen generate --quiet)
xcode() { xcodebuild -project ios/Hematite.xcodeproj -scheme Hematite -configuration Release -derivedDataPath ios/build/derived -quiet "$@" 2>&1 | sed -E '/^(Failed frontend command|\/Applications\/Xcode.app\/.*swift-frontend)/d'; }
products=ios/build/derived/Build/Products
case "$mode" in
  sim) xcode -destination 'generic/platform=iOS Simulator' build
    echo "Built $PWD/$products/Release-iphonesimulator/Hematite.app" ;;
  test) rm -rf ios/build/tests.xcresult
    xcode -destination "id=${SIMULATOR:?Set SIMULATOR to a simulator id}" -resultBundlePath ios/build/tests.xcresult ENABLE_TESTABILITY=YES test ;;
  phone|install)
    xcode -destination 'generic/platform=iOS' -allowProvisioningUpdates \
      DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" HEMATITE_BUNDLE_ID="$BUNDLE_ID" build
    echo "Built $PWD/$products/Release-iphoneos/Hematite.app"
    if [[ "$mode" == install ]]; then
      xcrun devicectl device install app --device "${PHONE:?Set PHONE to a paired iPhone id}" "$products/Release-iphoneos/Hematite.app"
    fi ;;
esac
