# Temporary: build the sample app, photograph every screen and print the pictures.
set -euo pipefail
command -v xcodegen || brew install xcodegen >/dev/null
cp apps/ios/Share/ShareViewController.swift apps/ios/App/TmpShare.swift
python3 - <<'P'
p='apps/ios/App/FeedbackApp.swift'; s=open(p).read()
s=s.replace("WindowGroup { FeedbackList() }","WindowGroup { TmpRoot() }",1)
s+='''
struct TmpRoot: View {
    static let shared: [NSItemProvider] = {
        let url = URL.temporaryDirectory.appending(path: "Screenshot.png")
        try! sampleScreenshot(rows: 6).write(to: url)
        return [NSItemProvider(contentsOf: url)!]
    }()
    var body: some View {
        if UserDefaults.standard.string(forKey: "UFBTmp") == "share" {
            Color.gray.sheet(isPresented: .constant(true)) { ShareView(providers: Self.shared) { _ in } }
        } else { FeedbackList() }
    }
}
'''
open(p,'w').write(s)
P
xcodegen generate --spec apps/ios/project.yml >/dev/null
id=$(xcrun simctl list devices available | grep -E "iPhone 1[78] ?(Pro )?\(" | head -1 | grep -oE '[0-9A-F-]{36}')
xcrun simctl list devices available | grep "$id"
xcrun simctl boot "$id"
xcodebuild build -project apps/ios/Feedback.xcodeproj -scheme Feedback -destination "id=$id" -derivedDataPath /tmp/dd CODE_SIGN_IDENTITY=- > /tmp/build.log 2>&1 || { grep -E "error:" /tmp/build.log | sort -u | head -40; exit 1; }
app=$(find /tmp/dd/Build/Products -maxdepth 2 -name Feedback.app | head -1)
xcrun simctl bootstatus "$id" -b >/dev/null
xcrun simctl install "$id" "$app"
bundle=com.fulbloom.ufb.prototype
xcrun simctl status_bar "$id" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3
mkdir -p /tmp/shots
xcrun simctl launch "$id" $bundle -UFBSamples YES >/dev/null; sleep 12
for look in light dark; do
  xcrun simctl ui "$id" appearance $look; sleep 1
  for screen in list new draft email github account asks security unconfirmed sent share; do
    xcrun simctl launch --terminate-running-process "$id" $bundle -UFBSamples YES -UFBSampleScreen $screen -UFBTmp $screen >/dev/null
    sleep 5
    xcrun simctl io "$id" screenshot --type=png "/tmp/shots/$screen-$look.png" >/dev/null 2>&1
    sips -Z 1748 -s format jpeg -s formatOptions 80 "/tmp/shots/$screen-$look.png" --out "/tmp/shots/$screen-$look.jpg" >/dev/null
    echo "BEGIN $screen-$look.jpg"; base64 -b 120 -i "/tmp/shots/$screen-$look.jpg"; echo "END $screen-$look.jpg"
  done
done
