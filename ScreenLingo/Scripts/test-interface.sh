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

iphone=$(newest 'iPhone \d+ Pro')
ipad=$(newest 'iPad Pro 1[13].*')
xcrun simctl list devices | grep -E "$iphone|$ipad"
# Started here, so that they are still there after a run and can be given another appearance.
xcrun simctl bootstatus "$iphone" -b > /dev/null

# Signed for this Mac alone, which the simulator needs for notifications and the app group.
if ! xcodebuild build-for-testing -project ScreenLingo.xcodeproj -scheme ScreenLingo \
  -destination "generic/platform=iOS Simulator" -derivedDataPath build/derived-tests ONLY_ACTIVE_ARCH=NO ARCHS=arm64 \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= COMPILER_INDEX_STORE_ENABLE=NO > build/interface-build.log 2>&1; then
  grep -E "error:|FAILED" build/interface-build.log | sort -u | head -60
  exit 1
fi
plan=$(ls build/derived-tests/Build/Products/*.xctestrun)

status=0
# run <folder of the pictures> <simulator> <further arguments of xcodebuild>
run() {
  local name=$1 device=$2
  shift 2
  xcodebuild test-without-building -xctestrun "$plan" -destination "id=$device" -parallel-testing-enabled NO \
    -resultBundlePath "build/$name.xcresult" "$@" > "build/interface-$name.log" 2>&1 || status=$?
  grep -E "error:|Test Case.*(passed|failed)|TEST (SUCCEEDED|FAILED)" "build/interface-$name.log" | sort -u | head -100 || true
  # What iOS says about a call that keeps the main thread waiting: on a busy iPhone the app stands still.
  if grep "can lead to UI unresponsiveness" "build/interface-$name.log" | sort -u; then status=1; fi
  xcrun xcresulttool export attachments --path "build/$name.xcresult" --output-path "build/pictures/$name" || true
}

tests=InterfaceTests/InterfaceTests
run iphone "$iphone" -skip-testing:$tests/testDarkMode
xcrun simctl spawn "$iphone" log show --last 30m --style compact --info \
  --predicate 'process == "ScreenLingo" AND subsystem BEGINSWITH "com.apple.UserNotifications"
    OR process == "SpringBoard" AND eventMessage CONTAINS "app.screenlingo" AND eventMessage CONTAINS[c] "notification"' \
  > build/interface-notifications.log 2>&1 || true
xcrun simctl spawn "$iphone" log show --last 60m --style compact --info --predicate 'subsystem == "app.screenlingo"' \
  > build/interface-app.log 2>&1 || true
# The service of the simulators now and then drops a connection.
for _ in 1 2 3; do
  xcrun simctl bootstatus "$iphone" -b > /dev/null && xcrun simctl ui "$iphone" appearance dark && break
  sleep 10
done
run dark "$iphone" -only-testing:$tests/testDarkMode
# The wider layouts, on a smaller set of screens.
xcrun simctl shutdown "$iphone" || true
# The first start of an iPad takes longer than a test waits for the app.
xcrun simctl bootstatus "$ipad" -b > /dev/null || true
run ipad "$ipad" -only-testing:$tests/testTabs -only-testing:$tests/testImage -only-testing:$tests/testBook
exit $status
