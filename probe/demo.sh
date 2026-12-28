#!/bin/bash
# Records the simulator while the demo tests run. After Scripts/test-interface.sh has built everything.
cd "$(dirname "$0")/../ScreenLingo"
mkdir -p build/video
node Tests/ui/server.js > build/server-demo.log 2>&1 & server=$!
iphone=$(xcrun simctl list devices booted --json | python3 -c 'import json,sys; print([d["udid"] for v in json.load(sys.stdin)["devices"].values() for d in v if d["name"].startswith("iPhone")][0])')
xcrun simctl spawn "$iphone" defaults write -g AppleLanguages -array it-IT
xcrun simctl spawn "$iphone" defaults write -g AppleLocale it_IT
xcrun simctl shutdown "$iphone"; sleep 3; xcrun simctl bootstatus "$iphone" -b > /dev/null
xcrun simctl status_bar "$iphone" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularMode active --cellularBars 4 --operatorName ''
plan=$(ls build/derived-tests/Build/Products/*.xctestrun)
record() {
  xcrun simctl io "$iphone" recordVideo --codec=h264 --force "build/video/$1.mov" > "build/video/$1.txt" 2>&1 & local pid=$!
  sleep 2
  xcodebuild test-without-building -xctestrun "$plan" -destination "id=$iphone" -parallel-testing-enabled NO \
    -resultBundlePath "build/demo-$1.xcresult" -only-testing:"InterfaceTests/DemoTests/$2" > "build/video/$1.log" 2>&1
  kill -INT $pid; wait $pid
  grep -E "error:|Test Case.*(passed|failed)|DEMO" "build/video/$1.log" | sort -u
  xcrun xcresulttool export attachments --path "build/demo-$1.xcresult" --output-path "build/video/$1-pictures" > /dev/null || true
}
for pair in "$@"; do record "${pair%%=*}" "${pair##*=}"; done
kill $server
