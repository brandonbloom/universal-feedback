# Official SDKs

The UFB project maintains these SDKs for applications that produce and deliver feedback. You can use an SDK to [embed a composer](web.html#embedding) in your product or build a [standalone feedback tool](model.html#feedback-entry). The SDKs share a [report builder model](builder.html). Apps can send directly or save a [bundle](bundle.html) offline.

See [Content types](content.html) for what you can attach, preview and annotate.

- **[Web](web.html)** — Add a feedback dialog to a page or use the JavaScript client behind your own UI.
- **[Swift](swift.html)** — Submit reports and resume transfers from iOS and macOS with Foundation.
- **[Go](go.html)** — Create bundles, read their contents through `fs.FS` and deliver them from programs and services.
- **[Python](python.html)** — Automate local bundle inspection, submission and follow-up from scripts.
- **[Android](android.html)** — Prepare, inspect and deliver reports from Kotlin or Java.

## Try Little List

[Open the web demo](demo.html) to see how a task list can offer an activity log with a report. Each SDK includes a Little List example. Choose a guide for setup instructions or open the source directly.

| SDK | Example source |
| --- | --- |
| [JavaScript](web.html#embedding) | [Web app](https://github.com/brandonbloom/universal-feedback/tree/main/web/examples/little-list) |
| [Swift](swift.html#swift-embedding) | [Swift executable](https://github.com/brandonbloom/universal-feedback/tree/main/swift/Examples/LittleList) |
| [Go](go.html#go-embedding) | [Go program](https://github.com/brandonbloom/universal-feedback/tree/main/examples/go) |
| [Python](python.html#python-embedding) | [Python module](https://github.com/brandonbloom/universal-feedback/tree/main/examples/python) |
| [Android](android.html#android-embedding) | [Android app](https://github.com/brandonbloom/universal-feedback/tree/main/android/examples/little-list) |

## How the SDKs work together

1. **Prepare a report locally.** Collect a message, files or both. Let the reporter review the destination and outgoing evidence.
2. **Run [Send checks](discovery.html#send-checks).** Combine your own rules with any published in the chosen destination’s `/.well-known/ufb.json`. All five SDKs evaluate them locally. Show who suggested each change and let the reporter edit or send anyway.
3. **Send the selection.** Let the SDK manage [delivery](delivery.html). A receipt can arrive before the last file finishes uploading.
4. **Retry safely.** Keep the prepared report and destination. Use resumable delivery for large files.

The SDKs are alpha under [StableVer](https://github.com/brandonbloom/StableVer). SDK versions and protocol drafts are independent. Check the receiver’s advertised draft before sending.

## Tools and apps

Use the [command line](cli.html) for terminal workflows or the [MCP server](mcp.html) to integrate with an MCP host.

Explore the [web app](web-app.html), [iOS app](ios.html), [macOS app](macos.html) and [browser extensions](extension.html) for Chromium and [Safari](safari.html).
