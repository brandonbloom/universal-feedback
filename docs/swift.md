# Swift SDK

[Official SDKs](clients.html) · Alpha 0.1.0

Add this repository as a Swift Package Manager dependency and link `UFB`, or `UFBUI` for the [ready-made form](#form). `UFBApp` is a [whole app](#app) for your own tracker. There are no tagged versions yet, so pin a commit.

```swift
.package(url: "https://github.com/brandonbloom/universal-feedback.git", revision: "<commit>")
```

Use Swift 5.9+, iOS 17+, macOS 14+ or tvOS 15+. Apple builds use CryptoKit and system zlib. Linux builds need the OpenSSL and zlib development packages (libssl-dev and zlib1g-dev on Debian).

<h2 id="swift-embedding">Embedding</h2>

Run the [Little List command-line example](https://github.com/brandonbloom/universal-feedback/blob/main/swift/Examples/LittleList/Sources/main.swift) from the repository root on macOS or Linux.

```sh
swift run --package-path swift/Examples/LittleList LittleList
```

Mark the sample task complete, enter a note or accept the suggestion, then choose whether to include the completion status. The example saves an unencrypted `little-list-<UUID>.ufb` in the working directory. Open it in [Bundle Studio](web-app.html), or with any unzip tool. Nothing is sent.

## Write a report

A report follows the [sink spec](sink.html). It needs a message or a file, and nothing else.

```swift
import UFB

let paths = Report.attachmentPaths(["Screenshot 12.png"])
let report = try Report(
    message: "The board went blank.\n\n" + Report.place(paths[0]) + "\n\nReloading helps.",
    fields: ["subject": "Blank board", "app": "Corkboard", "version": "2.4"],
    files: [paths[0]: pixels])
try report.archive().write(to: destination, options: .withoutOverwriting)
```

`attachmentPaths` keeps each file's own name and changes only what some systems can't store. Show the paths to the person before sending. `place` is optional. Files that the message doesn't place come after it.

`fields` takes any name. A file that answers a named request goes in `data/`, such as `data/system.json`.

The archive is a ZIP, unencrypted and assembled in memory. Allow memory for the files and the archive, and keep large ones off the main actor. A report without files can also be saved as text, from `report.markdown`.

<h2 id="form">Feedback form</h2>

The `UFBUI` library has a ready-made form for iPhone, iPad and Mac. UFB's own apps are built from the same parts. Link it beside `UFB` and put the modifier on your outermost view. It needs Xcode 26 or later.

```swift
import UFB
import UFBUI

ContentView()
    .feedbackForm(isPresented: $showingFeedback, fields: ["app": "Corkboard", "version": "2.4"]) { report in
        try await Connection.direct.send(report, to: destination)
    }
```

People write, place pictures between paragraphs, comment on them, attach files and paste. The form handles the rest:

- It pictures your window as it opens and suggests the picture. Nothing is included until the person adds it. Pass `suggestsScreenshot: false` to leave it out.
- `fields` go along with the report. People can read them and leave them out under **Privacy Controls**.
- Photos lose their location, likely passwords are underlined, and **Send** asks about anything that only the person can decide.
- The draft and its files save themselves in your app's own storage for 30 days. Closing the form or a failed send loses nothing.
- Your app chooses where reports go, and sends them however it likes. Return a `Delivery`. Its `ref` appears in the confirmation, such as “Feedback #45 sent”. To say why a report couldn't be sent, throw a `LocalizedError`.
- Leave out the closure if your app has nowhere to send, and the form saves a file instead.

| Option | Meaning |
| --- | --- |
| `visibility` | `.public` or `.private`. A public form says so, and asks before sending. |
| `notice` | Your own warning, such as “This creates a public issue.” |

If you present with UIKit or AppKit, host `FeedbackForm`. Take the picture before the form covers your app.

```swift
let form = FeedbackForm(fields: ["version": "2.4"], screenshot: FeedbackForm.screenshot()) { report in
    try await Connection.direct.send(report, to: destination)
}
present(UIHostingController(rootView: form), animated: true)
```

A window of your own needs `close:`, a closure that closes it.

The form doesn't ask for [extra fields](web.html) or offer a private route for security problems yet, and it can't send email. Use the web form or build your own for those.

Run the [Little List app](https://github.com/brandonbloom/universal-feedback/tree/main/swift/Examples/LittleListApp) in the iOS simulator or on your Mac, with a receiver on your Mac:

```sh
bin/ufb-server sink --tracker --dir "$(mktemp -d)" &
cd swift/Examples/LittleListApp && xcodegen generate && open LittleListApp.xcodeproj
```

<h2 id="app">A feedback app of your own</h2>

The `UFBApp` library is the whole [iPhone app](ios.html), for an app under your own name that reports to your own [private tracker](tracker.html). People don’t choose a destination, and the app opens on a new draft. It needs Xcode 26 or later.

```swift
import AppIntents
import SwiftUI
import UFBApp

@main struct ExampleFeedback: App {
    var body: some Scene {
        FeedbackScene(tracker: Tracker(name: "Example", address: URL(string: "https://feedback.example.org")!))
    }
}

// Lets Shortcuts find Compose Feedback.
struct ExamplePackage: AppIntentsPackage {
    static var includedPackages: [any AppIntentsPackage.Type] { [FeedbackIntents.self] }
}
```

The tracker has to accept [Apple’s proof](#app-proof) from your app’s bundle ID at `/device/`, as the one in `relay/` does.

For a share extension, link `UFBShare` and subclass `FeedbackShareController`. The extension’s bundle ID has to be the app’s with `.share` at the end. The app group is `group.` and the app’s bundle ID, for both. UFB’s own app in [`apps/ios`](https://github.com/brandonbloom/universal-feedback/tree/main/apps/ios) is set up the same way, without a tracker.

<h2 id="shake">Shake to give feedback</h2>

On iPhone and iPad, a shake can open your feedback screen. It's off unless you add it.

```swift
ContentView()
    .shakeToFeedback(isEnabled: shakeSetting) { showingFeedback = true }
    .feedbackForm(isPresented: $showingFeedback) { report in try await send(report) }
```

In UIKit, keep a `ShakeToFeedback` for as long as you want it to listen.

```swift
let shake = ShakeToFeedback { window in
    guard let root = window.rootViewController, root.presentedViewController == nil else { return }
    root.present(FeedbackViewController(), animated: true)
}
shake.start()
```

Keep a visible way to open feedback, and let people turn the shake off. If a shake would offer Undo, iOS keeps it. It uses the system's shake event, so there is no permission to ask for and **Device › Shake** works in Simulator. UIKit gives that event only to windows, so the first `start` wraps `UIWindow.motionEnded`. A window class of your own that overrides it must call `super`.

<h2 id="tv">Apple TV</h2>

The `UFBTV` library has a feedback screen for tvOS. Link it beside `UFB` and put the modifier on your outermost view.

```swift
ContentView()
    .tvFeedback(isPresented: $showingFeedback, fields: ["app": "Corkboard", "version": "2.4"]) { report in
        try await Connection.direct.send(report, to: destination)
    }
```

It pictures your app, then opens tvOS's keyboard, so someone can dictate, type with the remote or use their iPhone. Afterwards they see the message and the picture together, with **Send** in focus.

- The picture is included from the start, and people can remove it. Pass `includesScreenshot: false` if your app shows private things, and it's only suggested. Video is black in it.
- `fields` go along with the report, and **Details** on the screen lists them.
- The draft survives closing the screen and a failed send, for as long as your view does.
- Your app chooses where reports go, and sends them however it likes. Return a `Delivery`.
- An Apple TV has no files to save to and no web pages to open, so the screen only sends.

Run the [Little List TV app](https://github.com/brandonbloom/universal-feedback/tree/main/swift/Examples/LittleListTV) in the tvOS simulator with a receiver on your Mac:

```sh
bin/ufb-server sink --tracker --dir "$(mktemp -d)" &
cd swift/Examples/LittleListTV && xcodegen generate && open LittleListTV.xcodeproj
```

## Check for private details

```swift
let result = report.screened()
```

`findings` has the kinds of private details found, by path, without the matched text. `unchecked` lists the files that only a person can check, such as pictures. The check reads the message, fields, file names and text files up to 1 MiB. It misses things and removes nothing.

<h2 id="comments">Comments on files</h2>

```swift
let comments = [
    try FileComment(file: paths[0], comment: "This label is cut off.", point: .init(x: 0.25, y: 0.6)),
]
files[FileComment.path] = try FileComment.encode(comments)
```

A point is a fraction of the picture as it is displayed, from the top left. For a recording, pass `start` and optionally `end` in milliseconds.

## Recognize an address

A standalone composer can add its own [destination plugin](destinations.html). For example, a project with one support board could recognize a short name and a canonical address.

```swift
let board = DestinationPlugin(id: "org.example.board", name: "Example Board",
                              scheme: "ufb+example", patterns: ["@board", "ufb+example://example.org/board"]) { text in
    let address = "ufb+example://example.org/board"
    guard text == "@board" || text == address, let url = URL(string: address) else { return [] }
    return [("Example Board", url)]
}
let choices = DestinationPlugin.matches("@board", in: DestinationPlugin.builtIns + [board])
```

Use the same plugin list to show supported patterns and resolve input. Ask the person to choose if several recipients match. The host supplies any delivery behavior separately. Apps with a fixed receiver can skip matching.

## Send a report

```swift
let site = try await Site.find("example.org")
// Show the message, the files, site.name, site.send?.url and site.visibility first.
if let destination = site.send {
    let delivery = try await Connection.direct.send(report, to: destination)
}
```

`find` reads the site's own description of where feedback goes. It contacts only that origin, and drops the page address you give it. It refuses a public site that points into the person's own network. A site without an address for reports has an `email` instead. An embedded form that always sends to your own service can skip `find` and use `Site.Destination(url:)`.

When a person says that a report is about a [security problem](security.html), add the field `security: yes` and look for a private contact instead:

```swift
let contact = try await SecurityContact.find("example.org", site: site)
```

It reads the site's `security.txt`, and falls back to `site.security`. For a GitHub repository it gives the project's security page. `way` is an email address, a page to open or a phone number. Show it to the person before sending. If there is none, use the site's own address only if `visibility` is `private`.

If the report is larger than the site accepts and the site takes files later, the message goes first and the files follow. `stored` is called once the message itself is safe.

Keep the report until `send` returns with nothing in `missing`. Sending the same one again is safe and finishes an interrupted delivery. An answer other than success throws `RefusedReport` with its `status`. On a `URLError` the report may have arrived, so keep it and retry.

`Connection.direct` uses no cookies, saved passwords or cache, and follows no redirects. Use `.direct { sent, total in … }` to show progress. To add your app's sign-in, make your own `Connection` and refuse redirects in it too.

## Sign in

Some sites ask who is writing, and a few require it. `site.identity` says which, and `why`. Most sites have none, so you can skip this. The [identity spec](identity.html) has the rules for what to show.

Offer the sign-in beside the destination, and start it only when the person asks. Nothing about the report is sent.

```swift
let app = ClientApp(name: "Example", address: URL(string: "https://example.app/app.json"),
                    redirect: URL(string: "app.example:/signed-in")!)
let service = try await LoginService.find(for: destination.url, identity: site.identity)
// Show the site, its reason and service.host first.
let request = try await service.start(as: app)
// Open request.page in ASWebAuthenticationSession, never in your own web view.
let signIn = try await request.finish(returnedURL)
let connection = Connection.direct.signedIn(signIn)
```

`address` is a page with your app's [client ID metadata document](https://datatracker.ietf.org/doc/draft-ietf-oauth-client-id-metadata-document/), so that login services can recognize it without registration. If a service doesn't read those, the app registers itself. A service that allows neither throws `SignInError.unavailable`.

`signedIn` adds the token only to addresses that the sign-in covers. Show the person that it goes along, and let them leave it off unless the site requires it. `site.personal(for:)` reads what the site has for this person, such as their name in `person`. It can't change where a report goes.

Keep a `SignIn` in the Keychain, and never in a draft or a log. When it `expires(within: 60)`, or after a 401, replace it with `renewed()`. If that throws `SignInError.ended`, offer to sign in again. To sign out, delete it and call `revoke()`. If a site answers 401 without having said that it wants a sign-in, pass the `RefusedReport` to `find` instead of `identity`.

<h2 id="app-proof">Skip the sign-in</h2>

A private receiver that knows your app can accept its word instead of a person's. The app proves with Apple's App Attest that it is a genuine copy, as the [identity spec](identity.html) describes. The receiver's description then has `site.identity?.appAttest`.

```swift
let proof = AppProof(resource: URL(string: "https://feedback.example.org/device/")!)
let delivery = try await proof.connection().send(report, to: destination)
```

The first time, this makes a key and asks Apple about it. The token lasts a short while and goes only to addresses under `resource`. It needs a real iPhone, iPad or Apple TV, or a Mac with macOS 27. Extensions and command-line tools on a Mac can't do it. Where the system can't, `connection()` throws `AppProof.Failure.unsupported`.

## Follow a report

A [tracker](tracker.html) answers with a `report` address. Keep it private, because it may work for anyone who has it.

```swift
if let address = delivery.report {
    let tracked = try await Connection.direct.report(address)
    // tracked.status, tracked.needsReply and tracked.messages
    _ = try await Connection.direct.reply(Report(message: "Yes, it works now."), to: address)
}
```

`reports` lists the person's own reports, one page at a time, from `site.reports`. `remove` deletes one. Ask first.

## Verify locally

From the repository root, run `swift test --package-path swift` and `python -m swift.interop` with the Python SDK dependencies installed. The second command reads Swift's reports with the Python SDK. To test against a real receiver, start a disposable `ufb-server sink --tracker` and set `UFB_TEST_SINK` to its address.
