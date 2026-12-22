# ``UFB``

Prepare feedback in a Swift app, then save it or send it.

## Overview

A report can be one sentence. Writing it contacts no one.

```swift
let report = try Report(message: "Playback paused")
let archive = try report.archive()
```

Write the archive to a .ufb file that the person chooses. It is an unencrypted ZIP.
Ask before collecting anything, and show the files alongside what ``Report/screened()``
finds.

After the person approves, find out where the site takes feedback and send the report.

```swift
let site = try await Site.find("example.org")
if let destination = site.send {
    let delivery = try await Connection.direct.send(report, to: destination)
}
```

Keep the same report across retries.

## Topics

### Write

- ``Report``
- ``FileComment``
- ``Screening``
- ``InvalidReport``

### Send

- ``Site``
- ``Connection``
- ``Delivery``
- ``RefusedReport``

### Follow

- ``TrackedReport``

### Older format

- ``Manifest``
- ``Artifact``
- ``MediaComment``
- ``PrivacyCheck``
- ``Client``
