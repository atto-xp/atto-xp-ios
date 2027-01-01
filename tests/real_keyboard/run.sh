#!/usr/bin/env bash
# Runs RealKeyboardTest.swift against the press app from atto-xp-examples. Builds the UI
# test by hand, so no Xcode project is needed. It makes a simulator for itself and
# deletes it at the end. The first start is slow: to use one you already have, set
# AXP_SIM_UDID. Its keyboards become Japanese (romaji) and English.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd -P)"
out="${AXP_OUT:-$root/.build/real-keyboard}"
platform="$(xcrun --sdk iphonesimulator --show-sdk-platform-path)"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
target="$(uname -m)-apple-ios17.0-simulator"
frameworks="$platform/Developer/Library/Frameworks"
name=RealKeyboardTest
mkdir -p "$out"

AXP_APP_NAME=press AXP_SMOKE_C="$root/vendor/attoxp/atto-xp-examples/apps/press/long_word_smoke.c" \
  AXP_ACTION=build AXP_OUT="$out" bash "$root/scripts/build-sim.sh"

runner="$out/$name-Runner.app"
bundle="$runner/PlugIns/$name.xctest"
rm -rf "$runner"
cp -R "$platform/Developer/Library/Xcode/Agents/XCTRunner.app" "$runner"
mv "$runner/XCTRunner" "$runner/$name-Runner"
plutil -replace CFBundleExecutable -string "$name-Runner" "$runner/Info.plist"
plutil -replace CFBundleName -string "$name-Runner" "$runner/Info.plist"
plutil -replace CFBundleIdentifier -string org.attoxp.real-keyboard-test "$runner/Info.plist"
mkdir -p "$bundle"
cat > "$bundle/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>$name</string>
  <key>CFBundleIdentifier</key><string>org.attoxp.real-keyboard-test.bundle</string>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
</dict></plist>
PLIST
xcrun --sdk iphonesimulator swiftc -parse-as-library -swift-version 5 -module-name "$name" \
  -target "$target" -sdk "$sdk" -F "$frameworks" -I "$platform/Developer/usr/lib" -L "$platform/Developer/usr/lib" \
  -emit-library -Xlinker -bundle "$root/tests/real_keyboard/$name.swift" -o "$bundle/$name"
codesign --force --sign - "$bundle"
codesign --force --sign - "$runner"

cat > "$out/$name.xctestrun" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>__xctestrun_metadata__</key><dict><key>FormatVersion</key><integer>1</integer></dict>
  <key>$name</key><dict>
    <key>TestHostPath</key><string>__TESTROOT__/$name-Runner.app</string>
    <key>TestHostBundleIdentifier</key><string>org.attoxp.real-keyboard-test</string>
    <key>TestBundlePath</key><string>__TESTHOST__/PlugIns/$name.xctest</string>
    <key>UITargetAppPath</key><string>__TESTROOT__/press.app</string>
    <key>DependentProductPaths</key><array>
      <string>__TESTROOT__/$name-Runner.app</string><string>__TESTROOT__/press.app</string>
    </array>
    <key>IsUITestBundle</key><true/>
    <key>IsXCTRunnerHostedTestBundle</key><true/>
    <key>ProductModuleName</key><string>$name</string>
    <key>TestingEnvironmentVariables</key><dict>
      <key>DYLD_FRAMEWORK_PATH</key><string>$frameworks:$platform/Developer/Library/PrivateFrameworks</string>
      <key>DYLD_LIBRARY_PATH</key><string>$platform/Developer/usr/lib</string>
    </dict>
  </dict>
</dict></plist>
PLIST

device="${AXP_SIM_UDID:-}"
if [ -z "$device" ]; then
  device="$(xcrun simctl create attoxp-real-keyboard "${AXP_SIM_TYPE:-iPhone 16}")"
  trap 'xcrun simctl shutdown "$device" 2>/dev/null; xcrun simctl delete "$device"' EXIT
fi
xcrun simctl boot "$device" 2>/dev/null || true
xcrun simctl bootstatus "$device" -b >/dev/null
settings() { xcrun simctl spawn "$device" defaults write "$@"; }
settings -g AppleKeyboards -array 'ja_JP-Romaji@sw=QWERTY-Japanese;hw=Automatic' 'en_US@sw=QWERTY;hw=Automatic'
settings -g AppleKeyboardsExpanded -int 1 # otherwise iOS puts its default list back
settings com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true

rm -rf "$out/result.xcresult"
status=0
xcodebuild test-without-building -xctestrun "$out/$name.xctestrun" -destination "id=$device" \
  -resultBundlePath "$out/result.xcresult" > "$out/test.log" 2>&1 || status=$?
xcrun simctl io "$device" screenshot "$out/smoke.png" >/dev/null 2>&1 || true
grep -E 'error:|Test Case|Executed' "$out/test.log" || tail -40 "$out/test.log"
if [ "$status" -ne 0 ] || ! grep -q "testPressInTheMiddleOfAWord]' passed" "$out/test.log"; then
  echo "REAL_KEYBOARD_TEST FAIL" >&2
  exit 1
fi
echo "REAL_KEYBOARD_TEST PASS"
