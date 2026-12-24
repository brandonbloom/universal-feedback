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

A standalone composer can recognize an address locally before asking a site for its
feedback description. Supply the plugins your app supports. If several destinations
match, let the person choose. A match identifies a recipient, without granting
permission to send.

```swift
let matches = DestinationPlugin.matches("github.com/example/board", in: [.email, .github, .website])
// matches.first?.url is ufb+github://github.com/example/board
```

Use ``DestinationPlugin`` to add other integrations. Keep matching local and return
the same canonical URL for every spelling of a destination. A GitHub match
identifies a repository without contacting GitHub or submitting an issue.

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

### Open feedback

On iPhone and iPad, `ShakeToFeedback` and the `shakeToFeedback(isEnabled:open:)` view
modifier open your feedback screen when someone shakes the device.

### Find a destination

- ``DestinationPlugin``
- ``DestinationMatch``

### Send

- ``Site``
- ``Connection``
- ``Delivery``
- ``RefusedReport``

### Sign in

- ``Identity``
- ``ClientApp``
- ``LoginService``
- ``SignInRequest``
- ``SignIn``
- ``SignInError``

### Follow

- ``TrackedReport``
