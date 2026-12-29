#!/bin/bash
# phone.sh: adds the shortcut from the app, puts it on the Action button, runs it once. A slow simulator
# drops one step or another, so each is played until it worked, on a simulator started afresh.
cd "$(dirname "$0")/../ScreenLingo"
d=$(cat build/iphone); mkdir -p build/video build/done
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }
# Waits until the machine has little left to do, eight minutes at most.
settle() { for _ in $(seq 48); do l=$(sysctl -n vm.loadavg | awk '{print int($2)}'); [ "$l" -lt 7 ] && break; sleep 10; done; date +"PROBE %T settled at load $l"; }
step() { # step <test> <turn>
  [ -e "build/done/$1" ] && return 0
  rm -rf "build/$1.xcresult"
  limit 600 xcodebuild test-without-building -xctestrun build/derived-tests/Build/Products/*.xctestrun -destination "id=$d" -parallel-testing-enabled NO \
    -resultBundlePath "build/$1.xcresult" -only-testing:"InterfaceTests/ProbeTests/$1" > "build/step-$1.log" 2>&1; local result=$?
  grep -E "error:|Test Case.*(passed|failed)|PROBE" "build/step-$1.log" | cut -c1-220 | sort -u
  limit 120 xcrun xcresulttool export attachments --path "build/$1.xcresult" --output-path "build/pictures/$1-$2" > /dev/null
  [ $result = 0 ] && touch "build/done/$1"; return $result
}
node Tests/ui/server.js > /dev/null 2>&1 & server=$!
xcrun simctl ui "$d" appearance light
for turn in 1 2 3 4; do
  if [ $turn -gt 1 ]; then xcrun simctl shutdown "$d"; sleep 5; limit 600 xcrun simctl bootstatus "$d" -b > /dev/null; fi
  settle; rm -f build/done/test0First; step test0First $turn; settle
  step test1Screen $turn && step test3Action $turn && step test4Run $turn && break
done
kill $server; ls build/done
[ -e build/done/test4Run ] || exit 1
AS_IT_IS=1 ../probe/demo.sh "$d" shot=testScreenshot
node Tests/ui/server.js > /dev/null 2>&1 & server=$!
step test6Notifications 1 || step test6Notifications 2; kill $server; exit 0
