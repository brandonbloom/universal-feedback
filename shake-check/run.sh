set -uo pipefail
root=$PWD; app=$RUNNER_TEMP/Shake.app; id=org.ufb.shakecheck
xcodebuild -version
(cd swift && xcodebuild -scheme UFB -destination 'generic/platform=iOS Simulator' build 2>&1 | grep -E 'warning:|error:|BUILD' | sort -u | tail -20)
mkdir -p "$app"
xcrun -sdk iphonesimulator swiftc -parse-as-library -target "$(uname -m)-apple-ios17.0-simulator" \
  swift/Sources/UFB/ShakeToFeedback.swift shake-check/App.swift -o "$app/Shake" || exit 1
cat > "$app/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$id</string><key>CFBundleExecutable</key><string>Shake</string>
<key>CFBundleName</key><string>Shake</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string><key>CFBundleShortVersionString</key><string>1</string>
<key>MinimumOSVersion</key><string>17.0</string><key>UILaunchScreen</key><dict/></dict></plist>
P
device=$(xcrun simctl list devices available | grep -m1 -E 'iPhone' | grep -oE '[0-9A-F-]{36}')
xcrun simctl bootstatus "$device" -b >/dev/null; xcrun simctl list devices | grep Booted
xcrun simctl install "$device" "$app"
data=$(xcrun simctl get_app_container "$device" $id data)
for scenario in plain off empty typing typed-then-done sheet open-twice; do
  xcrun simctl terminate "$device" $id 2>/dev/null; rm -f "$data/Documents/log"
  xcrun simctl launch "$device" $id "$scenario" >/dev/null; sleep 6
  xcrun simctl spawn "$device" notifyutil -p com.apple.UIKit.SimulatorShake; sleep 3
  if [[ $scenario == open-twice ]]; then xcrun simctl spawn "$device" notifyutil -p com.apple.UIKit.SimulatorShake; sleep 2; fi
  echo "== $scenario"; cat "$data/Documents/log" 2>/dev/null
done
