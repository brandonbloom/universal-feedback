# Official SDKs

The UFB project maintains these SDKs for applications that produce and deliver feedback. You can use an SDK to [embed a composer](web.html#embedding) in your product or build a [standalone feedback tool](model.html#feedback-entry). Apps can send directly or save a copy offline.

See [Content types](content.html) for what you can attach, preview and annotate.

- **[Web](web.html)** — Add a feedback dialog to a page or [build your own](web.html#custom).
- **[Swift](swift.html)** — Add a feedback form to an iPhone, iPad, Mac or Apple TV app. Write reports, find where a site takes feedback and send, on Linux too.
- **[Go](go.html)** — Create bundles, read their contents through `fs.FS` and deliver them from programs and services.
- **[Python](python.html)** — Automate local bundle inspection, submission and follow-up from scripts.
- **[Android](android.html)** — Write, check and send reports from Kotlin or Java.

## Try Little List

[Open the web demo](demo.html) to see how a task list can offer an activity log with a report. Each SDK includes a Little List example. Choose a guide for setup instructions or open the source directly.

| SDK | Example source |
| --- | --- |
| [JavaScript](web.html#embedding) | [Web app](https://github.com/brandonbloom/universal-feedback/tree/main/web/examples/little-list) |
| [Swift](swift.html#swift-embedding) | [iPhone and Mac app](https://github.com/brandonbloom/universal-feedback/tree/main/swift/Examples/LittleListApp), [Swift executable](https://github.com/brandonbloom/universal-feedback/tree/main/swift/Examples/LittleList) |
| [Go](go.html#go-embedding) | [Go program](https://github.com/brandonbloom/universal-feedback/tree/main/examples/go) |
| [Python](python.html#python-embedding) | [Python module](https://github.com/brandonbloom/universal-feedback/tree/main/examples/python) |
| [Android](android.html#android-embedding) | [Android app](https://github.com/brandonbloom/universal-feedback/tree/main/android/examples/little-list), [Android TV app](https://github.com/brandonbloom/universal-feedback/tree/main/android/examples/little-list-tv) |

## How the SDKs work together

1. **Prepare a report locally.** Collect a message, files or both. Let the reporter review the destination and outgoing evidence.
2. **Send the selection.** The message is safe before the last large file finishes uploading.
3. **Retry safely.** Keep the prepared report and send the same one again.

Every SDK uses the [current format](sink.html).

The SDKs are alpha under [StableVer](https://github.com/brandonbloom/StableVer). SDK versions and protocol drafts are independent. Check the receiver’s advertised draft before sending.

## Tools and apps

Use the [command line](cli.html) for terminal workflows or the [MCP server](mcp.html) to integrate with an MCP host.

Explore the [web app](web-app.html), [iOS app](ios.html), [macOS app](macos.html) and [browser extension](extension.html).
