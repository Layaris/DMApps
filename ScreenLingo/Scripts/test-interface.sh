#!/bin/bash
# Runs the tests of the interface in a simulator and leaves the pictures in build/pictures.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
rm -rf build/*.xcresult build/pictures && mkdir -p build/pictures

node Tests/ui/server.js > build/server.log 2>&1 &
trap 'kill $!' EXIT

# The newest iOS and, on it, the newest model whose whole name matches.
newest() {
  xcrun simctl list devices available --json | python3 -c '
import json, re, sys
found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    if ".iOS-" not in runtime: continue
    # Runtimes made for one model carry its name among the numbers of the version.
    version = [int(part) for part in re.findall(r"-(\d+)(?=-|$)", runtime)]
    for device in devices:
        if re.fullmatch(sys.argv[1], device["name"]):
            model = [int(part) for part in re.findall(r"\d+", device["name"])]
            found.append((version, model, device["udid"]))
print(max(found)[-1])
' "$1"
}

status=0
# run <folder of the pictures> <model> <further arguments of xcodebuild>
run() {
  local name=$1 device
  device=$(newest "$2")
  shift 2
  xcrun simctl list devices | grep "$device"
  xcodebuild test -project ScreenLingo.xcodeproj -scheme ScreenLingo -destination "id=$device" \
    -derivedDataPath build/derived-tests -resultBundlePath "build/$name.xcresult" "$@" \
    CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO > "build/interface-$name.log" 2>&1 || status=$?
  grep -E "error:|Test Case.*(passed|failed)|TEST (SUCCEEDED|FAILED)" "build/interface-$name.log" | sort -u | head -100 || true
  xcrun xcresulttool export attachments --path "build/$name.xcresult" --output-path "build/pictures/$name" || true
}

run iphone 'iPhone \d+ Pro'
# The wider layouts, on a smaller set of screens.
run ipad 'iPad Pro 1[13].*' -only-testing:InterfaceTests/InterfaceTests/testTabs \
  -only-testing:InterfaceTests/InterfaceTests/testImage -only-testing:InterfaceTests/InterfaceTests/testBook
exit $status
