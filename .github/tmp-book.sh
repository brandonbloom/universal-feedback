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
@MainActor func tmpThread(_ screen: Samples.Screen, _ status: String, _ asks: Bool, _ messages: [[String: String]], reply: String = "") -> some View {
    let report = Samples.report(screen), library = Library(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
    let json: [String: Any] = ["report": "https://x.example/reports/1", "received": "2026-12-23T18:04:00Z", "ref": "#12", "status": status, "needsReply": asks, "messages": messages]
    let tracked = try! JSONDecoder().decode(TrackedReport.self, from: JSONSerialization.data(withJSONObject: json))
    let conversation = try! Conversation(report, in: library, tracked: tracked)
    if !reply.isEmpty {
        conversation.reply.message = reply
        try! conversation.reply.attach(sampleScreenshot(), name: "Kitchen.png", type: "image/png")
        conversation.reply.place(conversation.reply.files[0], at: conversation.reply.document.end)
    }
    var site = Site(send: .init(url: URL(string: "https://catalog.example/feedback")!)); site.visibility = .private
    return Editor(report: report, library: library, session: .app, signIns: .shared, found: ("https://catalog.example", site), conversation: conversation)
}
let tmpQuestion = ["id": "1", "from": "team", "time": "2026-12-24T20:15:00Z", "text": "Which list was it, and how many items does it have?"]
#Preview("T-asked") { tmpThread(.asked, "Needs information", true, [tmpQuestion]) }
#Preview("T-replying") { tmpThread(.asked, "Needs information", true, [tmpQuestion], reply: "The kitchen list. It has 140 items, and the page stops at about 50.") }
#Preview("T-fixed") { tmpThread(.sent, "Fixed in 2.5", false, [
    ["id": "1", "from": "team", "time": "2026-12-23T19:30:00Z", "text": "Thanks. We can see it too."],
    ["id": "2", "from": "reporter", "time": "2026-12-23T19:53:00Z", "text": "It happens every time with two filters, and about half the time with one.\\n\\nSwiping back does the same as the button."],
    ["id": "3", "from": "team", "time": "2026-12-24T17:20:00Z", "text": "That helped. This is fixed in 2.5."]]) }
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
