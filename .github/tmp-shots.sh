# Temporary: build the sample app, drive it, and print the pictures and a video. Pass "before" for the old look.
set -eu
t() { perl -e 'my $s=shift; my $p=fork; if(!$p){setpgrp(0,0); exec @ARGV or exit 127} $SIG{ALRM}=sub{kill "KILL",-$p; warn "GAVE UP @ARGV\n"; exit 124}; alarm $s; waitpid $p,0; exit($?>>8)' "$@"; }
which=$1 phase=$2
if [ "$phase" = prepare ]; then
command -v xcodegen || brew install xcodegen >/dev/null
if [ "$which" = before ]; then git rm -rq --cached apps/ios; rm -rf apps/ios apps/macos; git checkout 5fb4730 -- apps/ios apps/macos; fi
cp apps/ios/Share/ShareViewController.swift apps/ios/App/TmpShare.swift
python3 - "$which" <<'P'
import sys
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
        if UserDefaults.standard.string(forKey: "UFBSampleScreen") == "share" {
            Color.gray.sheet(isPresented: .constant(true)) { ShareView(providers: Self.shared) { _ in } }
        } else if UserDefaults.standard.string(forKey: "UFBSampleScreen") == "bare" {
            TmpBare()
        } else { FeedbackList() }
    }
}
struct TmpBare: View {
    @State private var text = ""
    var body: some View { TextEditor(text: $text).padding() }
}
'''
open(p,'w').write(s)
p='apps/ios/project.yml'; s=open(p).read()
i=s.index("schemes:")
s=s[:i]+"""  FeedbackUITests:
    type: bundle.ui-testing
    platform: iOS
    sources: [../../.github/tmp-ui]
    settings:
      PRODUCT_BUNDLE_IDENTIFIER: com.fulbloom.ufb.uitests
    dependencies:
      - target: Feedback
schemes:
  Tour:
    build:
      targets:
        Feedback: all
        FeedbackUITests: [test]
    test:
      targets: [FeedbackUITests]
"""+s[i+9:]
open(p,'w').write(s)
P
python3 - <<'Q'
p='apps/ios/App/MessageEditor.swift'; s=open(p).read()
a='                view.text = text\n'; assert a in s
s=s.replace(a,'            view.accessibilityIdentifier = (view.accessibilityIdentifier ?? "") + "<" + String(view.text.suffix(6)) + ">" + String(text.suffix(6)) + ";"\n'+a)
open(p,'w').write(s)
Q
xcodegen generate --spec apps/ios/project.yml >/dev/null
exit
fi
id=$(t 60 xcrun simctl list devices available | grep iPhone | head -1 | grep -oE '[0-9A-F-]{36}')
xcrun simctl list devices available | grep "$id"
run() { t 330 xcodebuild "$@" -project apps/ios/Feedback.xcodeproj -scheme Tour -destination "id=$id" -derivedDataPath /tmp/dd CODE_SIGN_IDENTITY=- -parallel-testing-enabled NO; }
case $phase in
build)
run build-for-testing > /tmp/build.log 2>&1 || { grep -E "error:" /tmp/build.log | sort -u | head -40; exit 1; }
;;
screens)
t 90 xcrun simctl boot "$id" || true; t 200 xcrun simctl bootstatus "$id" | tail -1 || true; sleep 20; uptime
nice -n 10 perl -e 'alarm shift; exec @ARGV' 420 xcodebuild test-without-building -project apps/ios/Feedback.xcodeproj -scheme Tour -destination "id=$id" -derivedDataPath /tmp/dd CODE_SIGN_IDENTITY=- -parallel-testing-enabled NO -enableCodeCoverage NO -only-testing:FeedbackUITests/Screens/$TEST > /tmp/tour.log 2>&1 || true
uptime; grep -v '^[A-Za-z0-9+/=]*$' /tmp/tour.log | tail -30 | cut -c1-250
grep -a TYPED /tmp/tour.log || true
sed -n '/^BEGIN /,/^END /p' /tmp/tour.log
{ grep -E "error:|Executed" /tmp/tour.log || true; } | sort -u | head -20
;;
package)
# The app to try, with made-up feedback and no sending. It runs in Simulator.
app=/tmp/try/Feedback.app; mkdir -p /tmp/try; cp -R /tmp/dd/Build/Products/Debug-iphonesimulator/Feedback.app $app
plutil -replace UFBSamples -bool true $app/Info.plist
codesign -d --entitlements /tmp/ent.plist --xml $app 2>/dev/null || true
plutil -p /tmp/ent.plist || true
codesign -f -s - --preserve-metadata=entitlements $app
lipo -archs $app/Feedback; codesign -v --deep $app; du -sh $app
(cd /tmp/try && ditto -c -k --keepParent Feedback.app /tmp/app.zip); ls -la /tmp/app.zip
echo "BEGIN app.zip"; base64 -b 120 -i /tmp/app.zip; echo "END app.zip"
;;
tour)
t 90 xcrun simctl boot "$id" || true; t 200 xcrun simctl bootstatus "$id" | tail -3 || true
t 30 xcrun simctl spawn "$id" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true
t 30 xcrun simctl status_bar "$id" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
if [ "$RECORD" = yes ]; then
perl -e 'alarm shift; exec @ARGV' 330 xcrun simctl io "$id" recordVideo --codec h264 --force /tmp/tour.mp4 > /tmp/rec.log 2>&1 &
echo $! > /tmp/rec
fi; date
run test-without-building -only-testing:FeedbackUITests/Tour > /tmp/tour.log 2>&1 || true
date; if [ -e /tmp/rec ]; then kill -INT "$(cat /tmp/rec)" || true; sleep 5; fi
t 40 xcrun simctl shutdown all || true; pkill -9 -f CoreSimulator || true; date
sed -n '/^BEGIN /,/^END /p' /tmp/tour.log || true
sed '/^BEGIN /,/^END /d' /tmp/tour.log | tail -60 | cut -c1-300
cat /tmp/rec.log || true; ls -la /tmp/tour.mp4 || exit 0
t 60 avconvert -p Preset960x540 -s /tmp/tour.mp4 -o /tmp/small.mp4 --replace || cp /tmp/tour.mp4 /tmp/small.mp4
echo "BEGIN tour.mp4"; base64 -b 120 -i /tmp/small.mp4; echo "END tour.mp4"
;;
esac
