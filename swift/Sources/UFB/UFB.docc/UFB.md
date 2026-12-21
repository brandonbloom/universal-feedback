# ``UFB``

Prepare feedback in a Swift app and deliver it to a receiver.

## Overview

Create a local declaration and show the reporter what will be sent.
After approval, submit the declaration and retain the receipt for retries.

```swift
let manifest = try Manifest(message: "Playback paused", app: "Player")
let client = Client(base: endpoint)
let receipt = try await client.submit(manifest)
let snapshot = try await client.read(receipt.id)
```

For a file, declare an artifact when building the manifest. After submission,
pass its original bytes to the client's upload method. Retry with the same
artifact and submission IDs to resume at the last acknowledged offset.

## Topics

### Capture

- ``Manifest``
- ``Artifact``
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
