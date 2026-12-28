#!/bin/bash
# Runs the tests of the interface in a simulator and leaves the pictures in build/pictures.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
rm -rf build/interface.xcresult build/pictures

node Tests/ui/server.js > build/server.log 2>&1 &
trap 'kill $!' EXIT

device=$(xcrun simctl list devices available --json | python3 -c '
import json, re, sys
runtimes = {name: found for name, found in json.load(sys.stdin)["devices"].items() if found and ".iOS-" in name}
print("Simulators:", *runtimes, sep="\n  ", file=sys.stderr)
# A runtime for a single model carries its name before the version.
version = lambda name: [int(part) for part in re.findall(r"-(\d+)(?=-|$)", name)]
newest = max(runtimes, key=version)
phones = [device for device in runtimes[newest] if device["name"].startswith(sys.argv[1])]
print(sorted(phones, key=lambda device: ("Pro" in device["name"], "Max" not in device["name"], device["name"]))[-1]["udid"])
' "${1:-iPhone}")
xcrun simctl list devices | grep "$device"
xcrun simctl boot "$device" || true

status=0
xcodebuild test -project ScreenLingo.xcodeproj -scheme ScreenLingo -destination "id=$device" \
  -derivedDataPath build/derived-tests -resultBundlePath build/interface.xcresult \
  CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO > build/interface.log 2>&1 || status=$?
grep -E "error:|Test Case.*(passed|failed)|TEST (SUCCEEDED|FAILED)" build/interface.log | sort -u | head -100 || true
xcrun xcresulttool export attachments --path build/interface.xcresult --output-path build/pictures || true
exit $status
