#!/bin/bash
set -euo pipefail
language="$1"
test_name="$2"
result="build/$language.xcresult"
screens="build/$language-screens"
status=0
xcodebuild test-without-building -project FocusVault.xcodeproj -scheme FocusVault \
  -destination "platform=iOS Simulator,id=$UDID" -destination-timeout 180 \
  -derivedDataPath build/LocalizationDerivedData -parallel-testing-enabled NO \
  -test-timeouts-enabled YES -default-test-execution-time-allowance 540 \
  -maximum-test-execution-time-allowance 540 -retry-tests-on-failure -test-iterations 2 \
  "-only-testing:FocusVaultUITests/LocalizationUITests/$test_name" \
  -resultBundlePath "$result" 2>&1 | tee "build/$language.log" || status=$?
if test -f "$result/Info.plist"; then
  mkdir -p "$screens"
  xcrun xcresulttool export attachments --path "$result" --output-path "$screens"
fi
if (( status != 0 )); then exit "$status"; fi
grep -F "$test_name]' passed" "build/$language.log"
test -s "$screens/manifest.json"
