# Temporary: real Simulator pictures of the sample screens, then the app to try.
set -eu
t() { perl -e 'my $s=shift; my $p=fork; if(!$p){setpgrp(0,0); exec @ARGV or exit 127} $SIG{ALRM}=sub{kill "KILL",-$p; warn "GAVE UP @ARGV\n"; exit 124}; alarm $s; waitpid $p,0; exit($?>>8)' "$@"; }
command -v xcodegen || brew install xcodegen
xcodegen generate --spec apps/ios/project.yml
xcodebuild build -project apps/ios/Feedback.xcodeproj -scheme Feedback -destination "generic/platform=iOS Simulator" -derivedDataPath /tmp/dd ARCHS=arm64 CODE_SIGN_IDENTITY=- > /tmp/build.log 2>&1 || { grep error: /tmp/build.log; exit 1; }
bash .github/tmp-shots.sh after package
id=$(t 60 xcrun simctl list devices available | grep iPhone | head -1 | grep -oE '[0-9A-F-]{36}')
t 90 xcrun simctl boot "$id" || true; t 200 xcrun simctl bootstatus "$id" | tail -2 || true; sleep 20
t 60 xcrun simctl install "$id" /tmp/try/Feedback.app
for look in light dark; do
  t 30 xcrun simctl ui "$id" appearance $look || true
  for s in warm draft list email github unconfirmed asks; do
    t 30 xcrun simctl terminate "$id" com.fulbloom.ufb.prototype 2>/dev/null || true
    args="-UFBSampleScreen $s"; [ $s = list ] && args=""
    t 60 xcrun simctl launch "$id" com.fulbloom.ufb.prototype $args || true
    sleep 9; t 40 xcrun simctl io "$id" screenshot /tmp/s.png >/dev/null 2>&1 || continue
    [ $s = warm ] && continue
    sips -s format jpeg -s formatOptions 85 /tmp/s.png --out /tmp/s.jpg >/dev/null
    echo "BEGIN $s-$look.jpg"; base64 -b 120 -i /tmp/s.jpg; echo "END $s-$look.jpg"
  done
done
