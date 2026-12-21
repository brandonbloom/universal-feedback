# Swift SDK

[Official SDKs](clients.html) · Alpha 0.1.0

Add the local swift directory as a Swift Package Manager dependency and link UFB. Use Swift 5.9+, iOS 15+ or macOS 12+. Apple builds use CryptoKit and system zlib. Linux builds require OpenSSL and zlib development headers and libraries (libssl-dev and zlib1g-dev on Debian).

<h2 id="swift-embedding">Embedding</h2>

Run the [Little List command-line example](https://github.com/brandonbloom/universal-feedback/blob/main/swift/Examples/LittleList/Sources/main.swift) from the repository root on macOS or Linux.

```sh
swift run --package-path swift/Examples/LittleList LittleList
```

Mark the sample task complete, enter a note or accept the suggestion, then choose whether to include the completion status. The example saves an unencrypted `little-list-<UUID>.ufb` in the working directory. Open it in [Bundle Studio](web-app.html) to inspect the note and optional `status.txt`. Nothing is sent.

## Save offline

A note needs no account, endpoint or app metadata.

```swift
import Foundation
import UFB

func saveNote(to destination: URL) throws {
    let draft = try Manifest(message: "Playback paused", subject: "Playback issue")
    try draft.archive().write(to: destination, options: .atomic)
}
```

Use a user-selected .ufb destination. The [stored ZIP](bundle.html) is unencrypted and assembled in memory. Keep hashing and export off the main actor for large files. Allow memory for the original data and archive. The SDK exports archives with `feedback.yaml` and leaves archive reading to the Go and Python tools.

## Edit the draft

Collect optional evidence only with permission. Show the destination, editable subject, note, context and removable files together. Create a new manifest when content changes. For an unchanged AI suggestion pass `subjectSource: "generated"` after `subject:`. Leave the source nil for typed or edited subjects. Set both values to nil to clear the [subject](bundle.html#subjects).

```swift
let bytes = Data("Paused at 00:12".utf8)
let log = Artifact(name: "event.txt", mediaType: "text/plain", data: bytes)
let draft = try Manifest(artifacts: [log])
let parts = [log.id: bytes]
let checks = try draft.review(parts: parts)
```

Local review returns categories without matched values. It screens metadata including the subject and up to 1 MiB per UTF-8 text or JSON attachment. Missing bytes are pending. Larger files, unsupported formats, invalid UTF-8 and NUL-containing data are unchecked. Review can miss secrets and does no redaction. Call `try draft.archive(parts: parts)` to save locally. Export requires exactly the declared bytes, keyed by UUID, with matching lengths and SHA-256 digests.

## Send checks

Only after an explicit [destination lookup](discovery.html), call `let discovered = try await SendCheck.discover(at: endpoint)` with an absolute HTTPS URL (HTTP for loopback testing). The GET reveals a visit to that origin. It drops the path, query and fragment, rejects redirects and limits the descriptor to 32 KiB. If you already have the descriptor bytes, use `try SendCheck.parseDescriptor(bytes)`. Both APIs check the schema URL and extract only the Send checks. Keep results scoped to that origin. Clear them on destination changes or lookup failure and preserve the draft.

```swift
let local = [SendCheck(id: "screenshot", ifMissing: .image,
                       message: "Include a screenshot?", whenContains: "layout")].compactMap { $0 }
let findings = sendFindings(message: draft.message, mediaTypes: draft.artifacts.map(\.mediaType),
                           local: local, discovered: discovered)
```

Evaluation runs offline and also accepts raw inputs before manifest creation. Each source allows up to 16 rules. Oversized lists are ignored. The first valid rule per ID wins within each source. Local findings precede destination findings, even for matching IDs. Omit `whenContains` for an unconditional check or supply a literal substring with ASCII case-insensitive matching. Check for missing text with `.message`, any attachment with `.file`, or a MIME type prefix with `.image` or `.video`.

Display each `finding.check.message` as plain text. For `finding.source == .destination`, identify the destination that supplied it. Offer Cancel to edit or Continue to proceed through the usual safeguards. Keep privacy review and validation independent. Submission never looks up or runs these optional checks automatically.

## Send

```swift
let client = Client(base: endpoint)
let receipt = try await client.submit(draft)
try await client.upload(bytes, artifact: log, to: receipt.id)
```

Run this code when the reporter chooses **Send**. Use a trusted receiver origin. A receipt confirms acceptance of the declaration. Keep the manifest, IDs and bytes for retries. Upload reads the acknowledged offset and verifies the local bytes before transferring. A note-only submission needs just submit.

Check capabilities before using optional operations. Use read and history for snapshots, privacy for receiver screening results, download for verified evidence and append for follow-up notes. Confirm before calling excise. Deletion affects the receiver's copy only. Inject a Transport to customize networking or a Receiver for application tests.

## Verify locally

From the repository root, run `swift test --package-path swift` and `python -m swift.interop` with the Python SDK dependencies installed. The second command checks Swift exports with the Python archive reader. The live test requires UFB_TEST_URL pointing to a disposable test receiver and exercises deletion of a synthetic report.
