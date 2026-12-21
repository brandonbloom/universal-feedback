# Official SDKs

The UFB project maintains these SDKs for applications that produce and deliver feedback. They share a [bundle format](bundle.html) and [delivery protocol](delivery.html), so reports from different platforms can reach the same receiver.

- **[Web](web.html)** — Add a feedback dialog to a page or use the JavaScript client behind your own UI.
- **[Swift](swift.html)** — Submit reports and resume transfers from iOS and macOS with Foundation.
- **[Go](go.html)** — Create bundles, read their contents through `fs.FS` and deliver them from programs and services.
- **[Python](python.html)** — Automate local bundle inspection, submission and follow-up from scripts.
- **[Android](android.html)** — Prepare, inspect and deliver reports from Kotlin or Java.

## How the SDKs work together

1. **Prepare a report locally.** Collect a message, files or both. Let the reporter review the destination and outgoing evidence.
2. **Submit the manifest.** The receipt tells you the receiver has accepted the report. Files can still be uploading.
3. **Resume interrupted transfers.** Keep the same manifest, IDs and bytes. Ask the receiver how much of each file it already has.

The SDKs are alpha under [StableVer](https://github.com/brandonbloom/StableVer). SDK versions and protocol drafts are independent. Check the receiver’s advertised draft before sending.

## Tools and apps

Use the [command line](cli.html) for terminal workflows or the [MCP server](mcp.html) to integrate with an MCP host.

Explore the [web app](web-app.html), [iOS app](ios.html), [macOS app](macos.html) and [browser extension](extension.html).
