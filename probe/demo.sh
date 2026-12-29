#!/bin/bash
# demo.sh <simulator> <name>=<test>…: records it while the demo tests run. Everything is built already.
cd "$(dirname "$0")/../ScreenLingo"
mkdir -p build/video
device=$1; shift
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
node Tests/ui/server.js > build/server-demo.log 2>&1 & server=$!
if [ -z "$AS_IT_IS" ]; then
# Written while it is off: a slow simulator refuses the commands of the first minutes.
xcrun simctl shutdown "$device" 2> /dev/null; sleep 5
settings="$HOME/Library/Developer/CoreSimulator/Devices/$device/data/Library/Preferences/.GlobalPreferences"
defaults write "$settings" AppleLanguages -array it-IT; defaults write "$settings" AppleLocale it_IT
limit 900 xcrun simctl bootstatus "$device" -b > /dev/null; date +"%T started"
fi
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularMode active --cellularBars 4 --operatorName ''
plan=$(ls build/derived-tests/Build/Products/*.xctestrun)
xcrun simctl ui "$device" appearance light
only() { limit 480 xcodebuild test-without-building -xctestrun "$plan" -destination "id=$device" -parallel-testing-enabled NO "$@"; }
for take in 1 2; do only -only-testing:InterfaceTests/DemoTests/testWarmUp > "build/video/warm-$take.log" 2>&1 && break; done
grep -hE "error:|Test Case.*(passed|failed)|DEMO" build/video/warm-*.log | sort -u
record() {
  rm -rf "build/demo-$1.xcresult"
  # Not through limit, so that the signal reaches the recorder itself.
  perl -e 'alarm shift; exec @ARGV' 520 xcrun simctl io "$device" recordVideo --codec=h264 --force "build/video/$1.mov" > "build/video/$1.txt" 2>&1 & local pid=$!
  sleep 2; date +"DEMO recording since about %s"
  only -resultBundlePath "build/demo-$1.xcresult" -only-testing:"InterfaceTests/DemoTests/$2" > "build/video/$1.log" 2>&1; local result=$?
  kill -INT $pid; for _ in $(seq 20); do kill -0 $pid 2> /dev/null || break; sleep 1; done; kill -9 $pid 2> /dev/null
  grep -E "error:|Test Case.*(passed|failed)|DEMO" "build/video/$1.log" | sort -u
  xcrun xcresulttool export attachments --path "build/demo-$1.xcresult" --output-path "build/video/$1-pictures" > /dev/null || true
  return $result
}
for pair in "$@"; do for take in 1 2 3; do record "${pair%%=*}-$take" "${pair##*=}" && break; done; done
xcrun simctl spawn "$device" log show --last 20m --style compact --info --predicate 'subsystem == "app.screenlingo.demo"' | tail -40
kill $server
