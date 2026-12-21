# ``UFB``

Prepare feedback in a Swift app and save it offline or send it to a receiver.

## Overview

A note alone can be exported without contacting a service.

```swift
let draft = try Manifest(message: "Playback paused")
let archive = try draft.archive()
```

Write the bytes to a user-selected .ufb file. The stored ZIP is unencrypted.
For optional evidence, ask before collecting and display the original bytes
alongside any findings from ``Manifest/review(parts:)``.

```swift
let file = Artifact(name: "log.txt", mediaType: "text/plain", data: bytes)
let report = try Manifest(artifacts: [file])
let parts = [file.id: bytes]
let checks = try report.review(parts: parts)
```

Review does no redaction. Allow removal and rebuild the manifest with a fresh
ID after edits. After approval, call ``Manifest/archive(parts:)`` with the same
parts for offline handoff, or send to a trusted receiver.

```swift
let client = Client(base: endpoint)
let receipt = try await client.submit(report)
try await client.upload(bytes, artifact: file, to: receipt.id)
```

Keep the same declaration and original bytes across retries. A receipt can
precede completed uploads. Check ``Client/capabilities()`` before using
optional features such as ``Client/privacy(_:)`` or ``Client/history()``.

## Topics

### Capture and review

- ``Manifest``
- ``Artifact``
- ``PrivacyCheck``
- ``Note``

### Delivery

- ``Client``
- ``Capabilities``
- ``Receipt``
- ``Transfer``
- ``Submission``
- ``FeedbackError``

### Integration

- ``Receiver``
- ``Transport``
- ``HTTPTransport``
