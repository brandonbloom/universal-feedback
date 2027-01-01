# Contributing to the Apple apps

The [Mac](macos.html) and [iOS](ios.html) apps use the local [Swift SDK](swift.html). Both Xcode projects bundle the [browser extension](extension.html#browsers) for Safari. The parts of a draft live in the SDK's `UFBUI` library, in `swift/Sources/UFBUI`: the message with its pictures, files, comments, privacy marks, **Subject**, **From** and the questions at **Send**. The apps and the SDK's [own form](swift.html#form) are all built from them, so test a change there in both apps and in `swift/Examples/LittleListApp`.

What only UFB's apps need is marked `@_spi(Apps) public`. Import it with `@_spi(Apps) import UFBUI`. Plain `public` is a promise to everyone who uses the SDK. **To**, accounts, conversations and settings belong to the apps and stay there.

## macOS

Build the menu bar app from the repository root with Xcode. The target is macOS 14 or later.

```sh
swift run --package-path apps/macos Feedback
```

Only one copy owns the menu bar item. Save any draft and quit the running copy before switching builds or changing launch arguments.

To open a blank composer with a local receiver port prefilled, append `-UFBPort 57704` to the run command, substituting your test port. This setting lasts for one launch. Review the destination before sending.

### Try every screen by hand

Debug builds can open every screen with made-up feedback. This mode saves nothing, sends nothing and never captures your screen. It can run next to your real app.

```sh
swift run --package-path apps/macos Feedback -UFBSamples YES
```

## Mac dogfooding

For an opt-in dogfood session, launch with both `-UFBPort 57704` and `-UFBApprovalDirectory "$HOME/Desktop/Feedback/approved"`. Use a trusted receiver and a private parent directory that already exists. At the configured loopback port, **Send** also lets Codex act on the message. The composer indicates when this applies. Attachments provide context only.

After confirmed delivery, the app records one `<lowercase-uuid>.sha256` file containing the lowercase SHA-256 digest of the exact UTF-8 manifest message, or of empty bytes for a file-only report. The owner directory uses mode 0700 and files use 0600. Anyone with access as the local user can create proofs. Treat digests as private. If the local handoff fails after delivery, fix directory access and retry the unchanged report. Offline export and other destinations skip the handoff.

### Keep a local build running

On a trusted Mac, one command installs the app and `ufb-server serve`, starts both at login and keeps them updated from main. It needs Xcode, XcodeGen, Go and a signed-in GitHub CLI on PATH, plus a private feedback directory. Save any open draft, quit a manually launched copy and stop a receiver on the same port first. If a login job runs that receiver, move its plist out of `~/Library/LaunchAgents` too.

```sh
git fetch origin main
git show origin/main:apps/macos/dogfood.py > /tmp/ufb-install.py
python3 /tmp/ufb-install.py --verified-tree origin/main --install \
  --port 57704 --directory "$HOME/Desktop/Feedback"
```

Add `--local-sender` to treat messages from local docs and Studio as your own. Read [what that trusts](receiver.html#single-user-browser-development) first. The receiver keeps reports in `feedback/` inside the directory and serves Bundle Studio at `/app/` on the same port. Set `XCODEGEN` to an absolute executable path if needed.

The installer signs builds with your Apple Development certificate if you have one. Choose **Always Allow** if macOS asks about the key. Without a certificate, macOS may ask for Screen Recording and folder access after every update. Set `UFB_SIGN_IDENTITY` to pick a specific certificate.

### Send to a tracker

To send to a private [tracker](https://github.com/brandonbloom/universal-feedback/tree/main/relay) instead of a receiver on this Mac, install with its address for devices, which ends in a slash:

```sh
python3 /tmp/ufb-install.py --verified-tree origin/main --install \
  --tracker https://feedback.example.org/device/
```

The tracker has to accept `com.fulbloom.ufb.mac:developer`, as its [`APP_BUNDLES` setting](https://github.com/brandonbloom/universal-feedback/tree/main/relay#phones-without-a-sign-in) describes, and the build needs your team’s certificate. This installs no receiver. If an earlier install left one, stop `com.fulbloom.ufb.receiver` and move its file out of `~/Library/LaunchAgents`. Bundle Studio and the local docs then have nothing to send to on this Mac, and there is no local handoff to Codex. Use [`ufb-server tracker`](cli.html) to work on reports.

### Automatic updates

Every minute a login job compares main with the installed version. When main moves, it runs the trusted builder below at low priority in its own clone, so your checkout stays untouched. It skips the screenshot comparison.

The app switches after 30 seconds with no open or minimized window, no unsaved draft and no transfer in progress. Saved drafts come back afterward. The receiver restarts right after the app, so both speak the same format, and it finishes open requests first. A change to only the receiver or Studio doesn't restart the app. An `ufb-server mcp` or event watcher process keeps its own version until you restart it.

A failed build leaves the running version in place. The updater retries twice, shows one notification and then waits for the next commit. Look in `update.log` and `receiver.log` under `~/Library/Application Support/UFB/Dogfood`. To retry the same commit, delete `update-failure.json` there.

To pause updates, run `launchctl bootout gui/$(id -u)/com.fulbloom.ufb.updater`. Use `com.fulbloom.ufb.composer` for the app, after saving any draft, or `com.fulbloom.ufb.receiver` for the receiver. Move the matching file out of `~/Library/LaunchAgents` to keep it off after login. To change options, stop the affected job and run the installer again.

## Mac previews and testing

### Review screens with SwiftBook

The draft, retry, recent feedback and sent feedback views use synthetic fixtures in `Previews.swift`. Open them in Xcode or run [SwiftBook](https://www.brandonbloom.name/SwiftBook/) on macOS 27 with Xcode 27 and Git LFS. The snapshot configuration pins SwiftBook 0.9.2. The normal app still targets macOS 14. Record on a Retina display, or a virtual one at 2x scale. A 1x display blurs the text and every comparison fails.

```sh
git lfs pull
cd apps/macos
cp PreviewTests/Package.resolved Package.resolved
UFB_SWIFTBOOK=1 SWIFTBOOK_CAPTURE=windowServer SWIFTBOOK_RECORD=never swift test --disable-automatic-resolution --filter SwiftBookSnapshots
```

Liquid Glass only shows in pictures from the window server, so your terminal needs Screen Recording permission and the screen must be unlocked.

Open `.build/swiftbook/review/index.html` to inspect differences. To accept a deliberate change, use `SWIFTBOOK_RECORD=all`, inspect the light and dark PNGs under `Snapshots`, then verify with recording disabled. Commit the reviewed files through Git LFS.

### CI trust boundary

GitHub-hosted Linux runners check pull requests. They parse the app sources and test the Swift package, but never build the apps. The nightly and manual full runs build them on GitHub's Macs, iPhone on `xcode-27` and Mac on `macos-latest`. The masking test needs accurate text recognition, which fails on the hosted macOS 27.0.1 image.

GitHub's standard runners are free for public repositories. Larger ones, such as `xcode-27-xlarge`, are not, so never ask for one. Never connect a self-hosted runner to this repository either, because a fork's pull request could run code on it.

Never put signing keys or other secrets in these jobs. To test a branch, use the **Mac** workflow.

```sh
gh api repos/brandonbloom/universal-feedback/actions/workflows/mac.yml/dispatches \
  -f ref=my-branch -f 'inputs[command]=swift test --package-path apps/macos'
```

The app updater doesn't use a runner. It pulls from main instead.

Before each update, the installed copy of `apps/macos/trusted_build.py` checks the official branch tip and each first-parent merge since the last verified commit against GitHub. Only merge commits and squash merges that GitHub signed qualify, for same-repository PRs opened and merged by the owner. Rebase merges don't. Direct pushes, divergent history and unverified changes stop updates. After reviewing a direct push yourself, run the installer again to accept it. Installing by hand vouches for that revision and its history.

The installer never replaces an existing copy of the trust gate. Review changes to it, then replace it manually. To check for an update right now, including the screenshot comparison, run it from the repository root.

```sh
git fetch origin main
/usr/bin/python3 -I "$HOME/Library/Application Support/UFB/Dogfood/trusted_build.py"
```

Look in the same folder for `swiftbook.log` and review artifacts. A failed comparison leaves the existing build running.

### Verification

```sh
swift test --package-path apps/macos
bash apps/macos/interop.sh
```

The first command runs local model tests and skips live delivery. The second requires Go and Python 3. It starts a disposable loopback receiver with a temporary database, verifies an archive with the Go CLI and tests delivery with a lost chunk response and replay.

Open the composer from a sample app. Check that a gray line names the app, and that a saved copy has it. Choose **×** and verify that the next copy omits it. In **Settings**, set **App Details** to **Ask** and verify that **Send** asks. Paste a made-up password and wait for the underline. Choose **Remove**, then **Put Back**, with the pointer, from the context menu and with VoiceOver. Add a photo with a location and verify that a saved copy has none.

### Screen capture checks

The composer uses ScreenCaptureKit. Screenshots require macOS 14 or later. Native silent MP4 recording uses `SCRecordingOutput` on macOS 15 or later. macOS 14 users can attach an existing clip. Automated tests use synthetic images and injected permission results. Keep CI and SwiftBook free of screen access.

For a manual check, use a test account with synthetic windows and no private content on any display.

1. With screen access disabled, open the composer and verify that no permission prompt appears. Use the system picker to select a single window.
2. With prior screen access, start a new draft. Save a bundle before choosing **+** and verify that it contains no screenshot. Send without choosing and check that the report has none. Then mention a screenshot and check that **Send** offers it once.
3. Try both display options, then select an app and multiple windows. Verify that direct display captures exclude the composer, filenames omit source names and each display has its own file.
4. Check the [access guide](macos.html#screen-access) with access off. Choose **Allow** and drag the app into the list. Verify that the panel follows the System Settings window, hides behind other apps and leaves once access is on. Repeat with **Quit & Reopen** and **Later**, with the back arrow, with Reduce Motion, and from Quick Feedback. In a Debug build, hold Option in the menu bar menu and choose **Replay Screen Access Setup** to turn access off, restart the app and start over. Your draft is kept.
5. Check recording playback, the 30-second limit, cancellation in both the menu bar and composer, and closing the draft mid-recording. Confirm that the resulting MP4 files have no audio tracks. Verify that a failed or oversized batch adds no files.
6. Open Quick Feedback with the shortcut while another app has a menu open. Check that the menu is in the picture and the cursor is in the message. Click a window, drag over an area and use both buttons, on each display. Record an area with Option held and stop from the icon. Check that Escape and switching apps close the form and keep the draft, and that typing, Command-V and Command-Z work while the other app stays in front.

## Mac roadmap

### Markdown editor evaluation

The composer edits plain text. For inline formatting, try [MarkdownKit](https://github.com/emdzej/MarkdownKit/tree/f9ba08545d57101846aaebaa473553198b4cb751) first. Its native editor displays Markdown as formatted text and reveals the markers on the active line. The draft can keep its Markdown source throughout editing and delivery. Start with bold, italics, inline code and lists. Keep file attachments separate from the message.

All 320 upstream tests passed on macOS at revision `f9ba085`. One integration risk remains. The [drop handler](https://github.com/emdzej/MarkdownKit/blob/f9ba08545d57101846aaebaa473553198b4cb751/Sources/MarkdownEngineCore/TextView/NativeTextView/NativeTextView%2BFileDrop.swift) passes file URLs to an asynchronous task. A screenshot can disappear before that task opens it. Preserve the composer's synchronous file opening and test with a file removed immediately after the drop. Returning no Markdown from the handler prevents a second copy of the filename in the message.

We also tested [ProseMirror's Markdown package](https://github.com/ProseMirror/prosemirror-markdown) 1.14.3 in Node and a disposable browser. Bold and undo worked in the browser. Its default round trip converted a single newline to a space and changed list markers. Rendering an image link attempted a network request, which the test blocked. A web editor would need offline resource controls and an exact source review after conversion.

Before adopting an editor, verify keyboard navigation, VoiceOver, input methods, paste and undo. Test a multiline log and a remote image URL with networking blocked. Confirm that closing and reopening the composer preserves the message byte for byte and that the local digest covers exactly the text sent. No editor dependency has been added.

<h3 id="testflight">Build and ship to TestFlight</h3>

From the repository root, run `ci/ios/testflight archive` with Xcode and XcodeGen on the path. Set `XCODEGEN` to the executable path if needed. This builds an unsigned iOS device archive under `.build/testflight/` and checks the app and embedded Safari and share extension identifiers, marketing versions and build numbers. Pull requests check script syntax. Full CI exercises the unsigned archive. Signing stays on the release Mac.

Release uses `com.fulbloom.ufb`, `com.fulbloom.ufb.safari` and `com.fulbloom.ufb.share`. Debug uses the prototype IDs so it can coexist with TestFlight. Register all three release IDs on the same team. Add the App Groups capability with `group.com.fulbloom.ufb` to the app and share IDs. Then [create one iOS app record](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app/) for the parent ID. Both extensions travel inside the app.

On a trusted Mac, set `DEVELOPMENT_TEAM`, `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_PATH` in the shell environment or in a private `~/.config/ufb/testflight.env` shell file. Point the last variable at the team API key file. Keep both files outside the checkout. Use a key authorized for cloud signing and uploads.

1. Start from a clean checkout of a main commit. Run `ci/ios/testflight export` to check automatic signing and the exported IPA without uploading.
2. Run `gh workflow run ci.yml --ref main` and verify every job passes on the exact candidate.
3. Run `ci/ios/testflight upload`. It rebuilds with a UTC build number, checks the signed app and extension, then uploads to Apple. Start separate builds in different minutes.
4. Check processing and any compliance prompts in App Store Connect. Confirm the build reaches the intended internal testers. Test on a physical device with an HTTPS test receiver. Loopback on a phone points to that phone.

### Remaining design checks

- Offer bounded diagnostics with source and time range.
- Open a saved bundle offline, inspect individual files and export a scrubbed copy in the app.
- Add persistent drafts and follow-up notes. The prototype has no background queue.

## iOS

The app targets iOS 17 or later. All of it is in the package at the repository root, so that [other apps can configure it](swift.html#app): `App` is `UFBApp` and `Share` is `UFBShare`. `Main` and `ShareExtension` only start them for UFB’s own app. Use synthetic data with a trusted test receiver and a separate test database.

### Xcode Cloud

Use `apps/ios/Feedback.xcodeproj` and the shared `Feedback` scheme. Generate the project locally before opening Xcode for setup. On the cloud builder, `apps/ios/ci_scripts/ci_post_clone.sh` verifies the pinned XcodeGen download and regenerates the project. To test this step in a clean checkout, run `CI_PRIMARY_REPOSITORY_PATH="$PWD" apps/ios/ci_scripts/ci_post_clone.sh` at the repository root.

For TestFlight, the workflow on main needs:

- A start condition for changes to `Package.swift`, `apps/ios`, `apps/safari`, `apps/macos/Sources/Feedback`, `extension`, `swift` or `web`, with auto-cancel on.
- A **Test** action for iOS that must pass. It runs the `FeedbackTests` target in the `Feedback` scheme. Pull requests only parse the Swift, so this and the archive are what stop a broken build.
- An **Archive** action for iOS with **TestFlight (Internal Testing Only)**.
- A **TestFlight Internal Testing** post-action for the tester group.

Use repository-relative directories such as `apps/ios` in the saved start condition. Xcode’s folder picker can save a local `file://` URL that never matches a push. When editing start conditions through the API, submit the manual and automatic rules together to keep both restricted to main.

After a matching merge, check that Xcode Cloud shows the merge commit and a branch change (`GIT_REF_CHANGE`) as the start reason. A manual build skips the file filters. Check the internal testing post-action separately to confirm delivery.

Apple signs these builds, so the workflow needs no key. Xcode Cloud numbers builds 1, 2, 3 within a version. The [script above](#testflight) uses much larger UTC build numbers, so use one uploader for each version. Raise `MARKETING_VERSION` in `apps/ios/project.yml` before switching between them. Version 0.2.0 is for Xcode Cloud.

### Run in Simulator

From the repository root, use Xcode and XcodeGen (tested with 2.49.1). Choose an installed simulator name.

```sh
cd apps/ios
xcodegen generate
xcodebuild test -scheme Feedback -destination 'platform=iOS Simulator,name=iPhone 17'
open Feedback.xcodeproj
```

Run the Feedback scheme in Simulator. The tests inject a synthetic transport and need no server. Regenerate the project after adding source files.

#### Try every iPhone screen by hand

Debug builds can open the app with made-up feedback. This mode forgets everything when it closes and sends nothing. Your own drafts and accounts stay out of it.

```sh
xcrun simctl launch booted com.fulbloom.ufb.prototype -UFBSamples YES
```

For a local test in Simulator, enter `http://127.0.0.1:57704` with your disposable receiver’s port. The app also accepts HTTP on `localhost`. It rejects redirects. A message alone takes one POST. Files require the receiver’s read and offset-upload operations. Photos loads the selected representation into memory before checking its size.

### Share extension

`FeedbackShare` accepts only explicitly shared items, saves offline and returns to the source app. It copies files into the app group without decoding them because share extensions have a small memory limit. The app moves each share into its private library when it becomes active, applies the destination preference and opens the newest one if no report is open. The extension never contacts a receiver and has no access to the originating app’s diagnostics.

To check it by hand, share a screenshot from the screenshot editor and from Photos, a file from Files and a page from Safari. Debug builds on a device need the prototype app group on your team.

### Review iPhone screens with SwiftBook

The [iOS guide](ios.html) uses light and dark images of the synthetic drafts and receipts in `App/Previews.swift`. The preview package pins SwiftBook 0.9.2 and requires Xcode 27 with an iOS 27 simulator. Verify all the images from the repository root.

```sh
git lfs pull
cd apps/ios
swift run swiftbook test --device iphone -j 1 --record never
```

For an intentional UI change, regenerate the images from `apps/ios` and verify them again.

```sh
swift run swiftbook test --device iphone -j 1 --record all
swift run swiftbook test --device iphone -j 1 --record never
```

Inspect both appearances in `.build/swiftbook/review/index.html` before committing the PNGs under `Snapshots/Feedback/Previews` through Git LFS.

### Remaining design checks

Planned work includes larger streaming transfers, background progress and flattened screenshot masks.

## Checking subjects on both platforms

On a device with Apple Intelligence available and an SDK that includes Foundation Models, type a message and pause. Check that the suggestion appears inline and that typing over it removes the generated label. Clear the field and confirm that Send leaves the subject out. On systems without the model, confirm that you can type a subject or send without one. Interrupt a send and verify that a retry preserves the original subject, message and files.
