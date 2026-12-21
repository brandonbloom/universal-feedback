# macOS app

**Alpha** · A native SwiftUI menu bar composer for macOS 14 or later. Build from the repository root with Xcode and the local [Swift SDK](swift.html). No installation or screen access is needed.

```sh
swift run --package-path apps/macos Feedback
```

Only one copy owns the menu bar item. Save any draft and quit the running copy before switching builds or changing launch arguments.

To open a blank composer with a local receiver port prefilled, append `-UFBPort 57704` to the run command, substituting your test port. This setting lasts for one launch. Review the destination before sending.

The Xcode app includes a [Safari Web Extension](safari.html) for capturing feedback from a browser tab.

<img class="screen" src="screens/mac-draft.png" alt="Mac feedback draft with an app label and a local receiver">

## Capture and review

1. Choose **Compose Feedback** from the speech bubbles menu or press Option-Shift-Command-F if the menu shows that shortcut. The shortcut is registered for the life of the process.
2. Write a message, paste a screenshot with Command-V, drag screenshots or other files onto the message field, or use **Choose Files**. Dropped files appear as attachments and leave your message unchanged. To include the frontmost app, check the suggested label. The app looks up its name, bundle identifier and version when available before activating the composer. The label travels as a single optional app string. Window titles and source paths are omitted.
3. To send the draft, choose **Send** or press Command-Return. To inspect or export it first, choose **Review**. Check the message, app label and filenames. Expand a UTF-8 preview for up to 4 KiB. **Edit** lets you remove a file or exclude context. The app snapshots bytes when you choose files. To incorporate later changes, remove and select the file again.
4. **Save Bundle** writes an unencrypted [bundle](bundle.html) offline. For **Send**, enter a trusted test receiver's port on 127.0.0.1. Only Send or Retry starts network activity. The app checks capabilities, submits the declaration, displays acceptance and confirms file completion separately.

Use synthetic samples only. Filenames, file contents and embedded metadata can disclose private information. There is no automatic scrubbing. Files must be nonempty, up to 16 files and 128 MiB total. The prototype holds selected data and archive output in memory.

Successful delivery closes the composer and clears the draft once the local handoff, if configured, succeeds. A failed send or handoff keeps the review open for retry. Manually closing the window preserves the draft until quit. **New** clears it locally. Retry uses the same ID, destination and bytes, resuming from receiver offsets. Editing content creates a new report and leaves any accepted copy at the receiver. Save before quitting to retain a portable copy for [CLI inspection, scrubbing or delivery](cli.html).

## Recent Feedback

Open **Recent Feedback** in the menu bar to see up to ten recent sends. Choose one to read its message, date and attachment names in a separate window. Your draft stays open. The Mac stores message text, report IDs, dates and filenames in `~/Library/Application Support/com.fulbloom.ufb.mac/recent.json`. Attachment bytes stay out of this index.

**Clear Local History** clears the list on this Mac. Reports at the receiver and local automation records remain intact. On first use with the local collector, the app can recover completed sends whose message matches this Mac’s delivery record. Clearing the list prevents that import from repeating.

<img class="screen" src="screens/mac-sent.png" alt="Sent feedback showing the message and attachment filename">

## Local dogfood sessions

For an opt-in dogfood session, launch with both `-UFBPort 57704` and `-UFBApprovalDirectory "$HOME/Desktop/Feedback/approved"`. Use a trusted receiver and a private parent directory that already exists. At the configured loopback port, **Send** also lets Codex act on the message. The composer indicates when this applies. Attachments provide context only.

After confirmed delivery, the app records one `<lowercase-uuid>.sha256` file containing the lowercase SHA-256 digest of the exact UTF-8 manifest message, or of empty bytes for a file-only report. The owner directory uses mode 0700 and files use 0600. Anyone with access as the local user can create proofs. Treat digests as private. If the local handoff fails after delivery, fix directory access and retry the unchanged report. Offline export and other destinations skip the handoff.

### Keep a local build running

Run the following from the repository root with XcodeGen on PATH, a local receiver running and a private feedback directory. Save any open draft and quit a manually launched copy before installing.

```sh
git fetch origin main
python3 apps/macos/dogfood.py --install --port 57704 --directory "$HOME/Desktop/Feedback"
```

The login service keeps one composer running. It restarts after Quit. Use the trusted local CI command below to stage changes from `origin/main`. Set `XCODEGEN` to an absolute executable path if needed. The app waits for closed windows, an empty draft and completed transfers before switching. A build failure leaves the running version in place. The collector and event watcher are separate processes.

To stop the managed composer, run `launchctl bootout gui/$(id -u)/com.fulbloom.ufb.composer` after saving any draft. Move `~/Library/LaunchAgents/com.fulbloom.ufb.composer.plist` out of LaunchAgents to disable startup at login.

## Review screens with SwiftBook

The draft, review, retry and sent message views use synthetic fixtures in `Previews.swift`. Open them in Xcode or run [SwiftBook](https://www.brandonbloom.name/SwiftBook/) on macOS 27 with Xcode 27 and Git LFS. The snapshot configuration pins SwiftBook 0.9.2. The normal app still targets macOS 14.

```sh
git lfs pull
cd apps/macos
cp PreviewTests/Package.resolved Package.resolved
UFB_SWIFTBOOK=1 SWIFTBOOK_CAPTURE=emulated SWIFTBOOK_RECORD=never swift test --disable-automatic-resolution --filter SwiftBookSnapshots
```

Open `.build/swiftbook/review/index.html` to inspect differences. To accept a deliberate change, use `SWIFTBOOK_RECORD=all`, inspect the light and dark PNGs under `Snapshots`, then verify with recording disabled. Commit the reviewed files through Git LFS.

### Local CI trust boundary

GitHub-hosted runners check pull requests. The local machine has no GitHub Actions runner listening for jobs. Install an independently reviewed copy of `apps/macos/trusted_build.py` outside the repository. Run it with Python isolated mode from the repository root after fetching main. It checks the official branch tip and each first-parent merge since the trusted baseline against GitHub. Only signed merges of same-repository PRs opened and merged by the owner qualify. Direct pushes, divergent history and unverified changes stop staging. Review the gate manually before replacing the installed copy.

The verified builder tests an isolated archive with recording disabled before installing a changed app. Look under `~/Library/Application Support/UFB/Dogfood` for `swiftbook.log` and review artifacts. A failed comparison leaves the existing build running.

## Verification

```sh
swift test --package-path apps/macos
bash apps/macos/interop.sh
```

The first command runs local model tests and skips live delivery. The second requires Go and Python 3. It starts a disposable loopback receiver with a temporary database, verifies an archive with the Go CLI and tests delivery with a lost chunk response and replay.

For a manual check, invoke from a sample app, leave its context unchecked and review a note alone. Reopen the composer, include the label, attach a synthetic text file and compare the preview with the saved bundle. Verify that New clears consent.

## Markdown editor evaluation

The composer edits plain text. For inline formatting, try [MarkdownKit](https://github.com/emdzej/MarkdownKit/tree/f9ba08545d57101846aaebaa473553198b4cb751) first. Its native editor displays Markdown as formatted text and reveals the markers on the active line. The draft can keep its Markdown source throughout editing, review and delivery. Start with bold, italics, inline code and lists. Keep file attachments separate from the message.

All 320 upstream tests passed on macOS at revision `f9ba085`. One integration risk remains. The [drop handler](https://github.com/emdzej/MarkdownKit/blob/f9ba08545d57101846aaebaa473553198b4cb751/Sources/MarkdownEngineCore/TextView/NativeTextView/NativeTextView%2BFileDrop.swift) passes file URLs to an asynchronous task. A screenshot can disappear before that task opens it. Preserve the composer's synchronous file opening and test with a file removed immediately after the drop. Returning no Markdown from the handler prevents a second copy of the filename in the message.

We also tested [ProseMirror's Markdown package](https://github.com/ProseMirror/prosemirror-markdown) 1.14.3 in Node and a disposable browser. Bold and undo worked in the browser. Its default round trip converted a single newline to a space and changed list markers. Rendering an image link attempted a network request, which the test blocked. A web editor would need offline resource controls and an exact source review after conversion.

Before adopting an editor, verify keyboard navigation, VoiceOver, input methods, paste and undo. Test a multiline log and a remote image URL with networking blocked. Confirm that opening and closing review preserves the message byte for byte and that the local digest covers exactly the text sent. No editor dependency has been added.

## Remaining design checks

- Offer a user-selected window capture and bounded diagnostics with source and time range.
- Open a saved bundle offline, inspect individual files and export a scrubbed copy in the app.
- Add persistent drafts and follow-up notes. The prototype has no background queue.
