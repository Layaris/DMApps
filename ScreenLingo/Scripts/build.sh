#!/bin/bash
# Builds the app for iPhone and packs it into build/ScreenLingo.ipa without an Apple account.
# Sideloadly or Xcode sign it again with yours; the entitlements travel in an ad hoc signature.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build

if ! xcodebuild build -project ScreenLingo.xcodeproj -scheme ScreenLingo -configuration Release \
  -destination "generic/platform=iOS" -derivedDataPath build/derived \
  -IDEBuildingContinueBuildingAfterErrors=YES CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO > build/build.log 2>&1; then
  grep -E "^[^ ].*error:|BUILD FAILED" build/build.log | grep -v "no such file" | sort -u | sed "s|$PWD/||" | head -300
  exit 1
fi
grep -E "warning:" build/build.log | sort -u | sed "s|$PWD/||" | head -60 || true

app=build/Payload/ScreenLingo.app
rm -rf build/Payload && mkdir -p build/Payload
cp -R build/derived/Build/Products/Release-iphoneos/ScreenLingo.app build/Payload/

sign() {
  # The team is unknown here; the tool that signs again fills it in.
  sed 's/\$(AppIdentifierPrefix)//' "Generated/$2.entitlements" > build/entitlements.plist
  codesign --force --sign - --entitlements build/entitlements.plist --generate-entitlement-der "$1"
}
for extension in "$app"/PlugIns/*.appex "$app"/Extensions/*.appex; do
  [ -d "$extension" ] && sign "$extension" "$(basename "$extension" .appex)"
done
sign "$app" ScreenLingo

(cd build && rm -f ScreenLingo.ipa && zip -qry ScreenLingo.ipa Payload)
du -h build/ScreenLingo.ipa
