set -uo pipefail
root=$PWD; app=$RUNNER_TEMP/Shake.app; id=org.ufb.shakecheck
xcodebuild -version
mkdir -p "$app"
xcrun -sdk iphonesimulator swiftc -parse-as-library -target "$(uname -m)-apple-ios17.0-simulator" \
  shake-check/App.swift -o "$app/Shake" || exit 1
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
xcrun simctl launch "$device" $id untouched; sleep 30
for scenario in focused blurred blurred-tap button untouched; do
  xcrun simctl terminate "$device" $id 2>/dev/null; rm -f "$data/Documents/log"
  xcrun simctl launch "$device" $id "$scenario" >/dev/null; sleep 9
  xcrun simctl spawn "$device" notifyutil -p com.apple.UIKit.SimulatorShake; sleep 3
  if [[ $scenario == open-twice ]]; then xcrun simctl spawn "$device" notifyutil -p com.apple.UIKit.SimulatorShake; sleep 2; fi
  echo "== $scenario"; xcrun simctl io "$device" screenshot --type=jpeg /tmp/s.jpg >/dev/null 2>&1; sips -Z 420 -s formatOptions 35 /tmp/s.jpg >/dev/null; echo "IMG $(base64 -i /tmp/s.jpg | tr -d "\n")"; cat "$data/Documents/log" 2>/dev/null
done
true
