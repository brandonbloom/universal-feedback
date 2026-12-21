# Swift SDK

[Official SDKs](clients.html) · Alpha 0.1.0

Add the local swift directory as a Swift Package Manager dependency and link UFB. Use Swift 5.9+, iOS 15+ or macOS 12+. Apple builds use CryptoKit and system zlib. Linux builds require OpenSSL and zlib development headers and libraries (libssl-dev and zlib1g-dev on Debian).

## Save offline

A note needs no account, endpoint or app metadata.

```swift
import Foundation
import UFB

func saveNote(to destination: URL) throws {
    let draft = try Manifest(message: "Playback paused", title: "Playback issue")
    try draft.archive().write(to: destination, options: .atomic)
}
```

Use a user-selected .ufb destination. The [stored ZIP](bundle.html) is unencrypted and assembled in memory. Keep hashing and export off the main actor for large files. Allow memory for the original data and archive. The SDK exports archives with `feedback.yaml` and leaves archive reading to the Go and Python tools.

## Edit the draft

Collect optional evidence only with permission. Show the destination, editable title, note, context and removable files together. Create a new manifest when content changes. For an unchanged AI suggestion pass `titleSource: "generated"` after `title:`. Leave the source nil for typed or edited titles. Set both values to nil to clear the [title](bundle.html#titles).

```swift
let bytes = Data("Paused at 00:12".utf8)
let log = Artifact(name: "event.txt", mediaType: "text/plain", data: bytes)
let draft = try Manifest(artifacts: [log])
let parts = [log.id: bytes]
let checks = try draft.review(parts: parts)
```

Local review returns categories without matched values. It screens metadata including the title and up to 1 MiB per UTF-8 text or JSON attachment. Missing bytes are pending. Larger files, unsupported formats, invalid UTF-8 and NUL-containing data are unchecked. Review can miss secrets and does no redaction. Call `try draft.archive(parts: parts)` to save locally. Export requires exactly the declared bytes, keyed by UUID, with matching lengths and SHA-256 digests.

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
