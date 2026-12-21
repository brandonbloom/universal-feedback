# macOS app

**Alpha** · A native SwiftUI menu bar composer for macOS 14 or later. Build from the repository root with Xcode and the local [Swift SDK](swift.html). No installation or screen access is needed.

```sh
swift run --package-path apps/macos Feedback
```

Only one copy owns the menu bar item. Save any draft and quit the running copy before switching builds or changing launch arguments.

To open a blank composer with a local receiver port prefilled, append `-UFBPort 57704` to the run command, substituting your test port. This setting lasts for one launch. Review the destination before sending.

The Xcode app includes a [Safari Web Extension](safari.html) for capturing feedback from a browser tab.

## Capture and review

1. Choose **Compose Feedback** from the speech bubbles menu or press Option-Shift-Command-F if the menu shows that shortcut. The shortcut is registered for the life of the process.
2. Write a message, drag screenshots or other files onto the message field, or use **Choose Files**. Dropped files appear as attachments and leave your message unchanged. To include the frontmost app, check the suggested label. The app looks up its name, bundle identifier and version when available before activating the composer. The label travels as a single optional app string. Window titles and source paths are omitted.
3. Select **Review**. Check the message, app label and filenames. Expand a UTF-8 preview for up to 4 KiB. **Edit** lets you remove a file or exclude context. The app snapshots bytes when you choose files. To incorporate later changes, remove and select the file again.
4. **Save Bundle** writes an unencrypted [bundle](bundle.html) offline. For **Send**, enter a trusted test receiver's port on 127.0.0.1. Only Send or Retry starts network activity. The app checks capabilities, submits the declaration, displays acceptance and confirms file completion separately.

Use synthetic samples only. Filenames, file contents and embedded metadata can disclose private information. There is no automatic scrubbing. Files must be nonempty, up to 16 files and 128 MiB total. The prototype holds selected data and archive output in memory.

Closing the window preserves the draft until quit. **New** clears it locally. Retry uses the same ID, destination and bytes, resuming from receiver offsets. Editing content creates a new report and leaves any accepted copy at the receiver. Save before quitting to retain a portable copy for [CLI inspection, scrubbing or delivery](cli.html).

## Local owner approval

For an opt-in dogfood session, launch with both `-UFBPort 57704` and `-UFBApprovalDirectory "$HOME/Desktop/Feedback/approved"`. Use a trusted receiver and a private parent directory that already exists. Only the configured loopback port offers **Send & Approve**. This makes the reviewed message eligible for automated UFB changes. Attachments are evidence only. Neither report text nor an HTTP submission grants approval.

After confirmed delivery, the app records one `<lowercase-uuid>.sha256` file containing the lowercase SHA-256 digest of the exact UTF-8 manifest message, or of empty bytes for a file-only report. The owner directory uses mode 0700 and files use 0600. Anyone with access as the local user can create proofs. Treat digests as private. If approval fails after delivery, fix directory access and retry the unchanged report. Offline export and other destinations skip approval.

## Verification

```sh
swift test --package-path apps/macos
bash apps/macos/interop.sh
```

The first command runs local model tests and skips live delivery. The second requires Go and Python 3. It starts a disposable loopback receiver with a temporary database, verifies an archive with the Go CLI and tests delivery with a lost chunk response and replay.

For a manual check, invoke from a sample app, leave its context unchecked and review a note alone. Reopen the composer, include the label, attach a synthetic text file and compare the preview with the saved bundle. Verify that New clears consent.

## Remaining design checks

- Offer a user-selected window capture and bounded diagnostics with source and time range.
- Open a saved bundle offline, inspect individual files and export a scrubbed copy in the app.
- Add persistent drafts, Sent and follow-up notes. The prototype has no background queue.
