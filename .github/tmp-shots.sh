# Temporary: build the sample app, drive it, and print the pictures and a video. Pass "before" for the old look.
set -euo pipefail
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
        } else { FeedbackList() }
    }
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
xcodegen generate --spec apps/ios/project.yml >/dev/null
exit
fi
id=$(xcrun simctl list devices available | grep iPhone | head -1 | grep -oE '[0-9A-F-]{36}')
xcrun simctl list devices available | grep "$id"
run() { perl -e 'alarm shift; exec @ARGV' 420 xcodebuild "$@" -project apps/ios/Feedback.xcodeproj -scheme Tour -destination "id=$id" -derivedDataPath /tmp/dd CODE_SIGN_IDENTITY=- -parallel-testing-enabled NO; }
case $phase in
build)
run build-for-testing > /tmp/build.log 2>&1 || { grep -E "error:" /tmp/build.log | sort -u | head -40; exit 1; }
;;
screens)
run test-without-building -only-testing:FeedbackUITests/Screens > /tmp/tour.log 2>&1 || true
sed -n '/^BEGIN /,/^END /p' /tmp/tour.log
grep -E "error:|Executed" /tmp/tour.log | sort -u | head -20
;;
tour)
xcrun simctl boot "$id"; perl -e 'alarm shift; exec @ARGV' 200 xcrun simctl bootstatus "$id" | tail -3 || true
(perl -e 'alarm shift; exec @ARGV' 400 xcrun simctl io "$id" recordVideo --codec h264 --force /tmp/tour.mp4 > /tmp/rec.log 2>&1 & echo $! > /tmp/rec)
run test-without-building -only-testing:FeedbackUITests/Tour > /tmp/tour.log 2>&1 || true
kill -INT "$(cat /tmp/rec)" || true; sleep 5
sed -n '/^BEGIN /,/^END /p' /tmp/tour.log || true
sed '/^BEGIN /,/^END /d' /tmp/tour.log | tail -60 | cut -c1-300
cat /tmp/rec.log; ls -la /tmp/tour.mp4 || exit 0
perl -e 'alarm shift; exec @ARGV' 60 avconvert -p Preset960x540 -s /tmp/tour.mp4 -o /tmp/small.mp4 --replace || cp /tmp/tour.mp4 /tmp/small.mp4
echo "BEGIN tour.mp4"; base64 -b 120 -i /tmp/small.mp4; echo "END tour.mp4"
;;
esac
