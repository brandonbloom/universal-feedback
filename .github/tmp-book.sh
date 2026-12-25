# Temporary: photograph every sample screen with SwiftBook. Pass "before" for the old look.
set -eu
which=$1
if [ "$which" = before ]; then git rm -rq --cached apps/ios; rm -rf apps/ios apps/macos; git checkout 5fb4730 -- apps/ios apps/macos; fi
cd apps/ios
rm -rf Snapshots; mkdir Snapshots
cp Share/ShareViewController.swift App/TmpShare.swift
python3 - <<'P'
import re
p='App/FeedbackApp.swift'; s=open(p).read()
s=s.replace("#if !SWIFT_PACKAGE\n","#if true\n",1)
i=s.index("@main struct FeedbackApp"); j=s.index("private struct FeedbackList"); s=s[:i]+s[j:]
s=s.replace("private struct FeedbackList","struct FeedbackList",1)
i=s.index("    func compose(_ message"); j=s.index("    // Open what was just shared"); s=s[:i]+s[j:]
open(p,'w').write(s)
p='App/Samples.swift'; s=open(p).read()
i=s.index("        // A build made for trying"); j=s.index("    }\n",i); s=s[:i]+"        true\n"+s[j:]
open(p,'w').write(s)
open('App/Previews.swift','a').write('''
#if DEBUG
@MainActor func tmpEditor(_ screen: Samples.Screen, asks: String? = nil) -> some View {
    var site = Site(send: .init(url: URL(string: "https://\\(asks ?? "x.example")/feedback")!))
    site.identity = Identity(required: false, why: "Hear back when it’s fixed.", resource: URL(string: "https://\\(asks ?? "x.example")/")!)
    return Editor(report: Samples.report(screen), library: Samples.library(), session: HouseholdSession(device: nil), signIns: .shared,
                  found: asks.map { ("https://" + $0, site) })
}
#Preview("T-list") { FeedbackList() }
#Preview("T-new") { tmpEditor(.new) }
#Preview("T-draft") { tmpEditor(.draft) }
#Preview("T-email") { tmpEditor(.email) }
#Preview("T-github") { tmpEditor(.github) }
#Preview("T-account") { tmpEditor(.account, asks: "feedback.example") }
#Preview("T-asks") { tmpEditor(.asks, asks: "board.example") }
#Preview("T-security") { tmpEditor(.security) }
#Preview("T-unconfirmed") { tmpEditor(.unconfirmed) }
#Preview("T-sent") { tmpEditor(.sent) }
#Preview("T-asked") { Editor(report: Samples.report(.asked), library: Samples.library(), session: .app, signIns: .shared) }
#Preview("T-share") {
    let url = URL.temporaryDirectory.appending(path: "Screenshot.png")
    try! sampleScreenshot(rows: 6).write(to: url)
    return ShareView(providers: [NSItemProvider(contentsOf: url)!]) { _ in }
}
#endif
''')
P
perl -e 'alarm shift; exec @ARGV' 900 swift run swiftbook test --device iphone -j 1 --record all > /tmp/book.log 2>&1 || true
{ grep -E "error:" /tmp/book.log || true; } | sort -u | head -30; tail -40 /tmp/book.log | cut -c1-400
find Snapshots -name '*.png' | sort | while read -r f; do
  n=$(basename "$(dirname "$f")"); look=light; case $f in *dark*) look=dark;; esac
  sips -s format jpeg -s formatOptions 82 "$f" --out /tmp/x.jpg >/dev/null
  echo "BEGIN ${n#T-}-$look.jpg"; base64 -b 120 -i /tmp/x.jpg; echo "END ${n#T-}-$look.jpg"
done

find Snapshots -name '*.png' | grep -v /T- | while read -r f; do
  echo "BEGIN $(echo "$f" | tr '/' '%')"; base64 -b 120 -i "$f"; echo "END x"
done
