# iOS app

SwiftUI alpha for iOS 17 and later. The app uses the local [Swift SDK](swift.html) for declarations, receipts and resumable uploads. Use synthetic data with a trusted test receiver.

The Xcode app includes a [Safari Web Extension](safari.html) for capturing feedback from a browser tab.

## Run in Simulator

From the repository root, use Xcode and XcodeGen (tested with 2.49.1). Choose an installed simulator name.

```sh
cd apps/ios
xcodegen generate
xcodebuild test -scheme Feedback -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
open Feedback.xcodeproj
```

Run the Feedback scheme in Simulator. The tests inject a synthetic transport and need no server. Regenerate the project after adding source files.

## Try the workflow

1. Tap New feedback. Write a sentence or select a photo or file. No diagnosis, account or receiver is needed to save a draft. Save draft stores a local copy. Cancel discards edits since the last save.
2. Reopen the draft. Enter an HTTPS origin without credentials, path or query. For Simulator testing, HTTP is also allowed on localhost or 127.0.0.1 with a disposable test port. Use a separate test database.
3. Choose **Send** directly from the draft or inspect it first. **Review** saves the draft and shows the destination, trimmed message, image previews, filenames, types, sizes and digests. Check files for secrets and location metadata. Edit to remove anything unwanted. The app collects no diagnostics.
4. Send feedback freezes the declaration and receiver on disk before the first request. The sender rejects redirects. Text alone needs a single POST. Files require the receiver's read and offset-upload operations.
5. Interrupt a transfer and reopen the report. Retry delivery recovers a missing receipt with the same declaration or resumes files under the saved receipt. Sent requires confirmation of all files. Copy to new draft creates new IDs and clears the receiver.
6. Swipe to delete a local copy. This leaves any receiver copy intact and removes the local ability to resume.

## Limits and next checks

Local copies include file bytes in protected Application Support storage excluded from backup. The app keeps copies until deletion. Imports are limited to 16 nonempty files totaling 16 MiB per report. Photos loads a selected representation into memory before the size check. Other files have metadata review only. Transfers run in the foreground and retries are manual.

Planned work includes offline bundle export, larger streaming transfers, background progress and flattened screenshot masks. A future share extension should accept only explicitly shared items, save offline and return to the source app without waiting for upload. It cannot assume access to the originating app's diagnostics.
