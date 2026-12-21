# SDKs and tools

All SDK features are **alpha** under [StableVer](https://github.com/brandonbloom/StableVer). The package version is 0.1.0. Protocol revisions use CalVer YYYY.MM.DD and are explicitly unstable. Check exact draft equality until compatibility rules are agreed.

- [Go SDK](go.html) reads and writes archives, exposes a filesystem and handles resumable delivery.
- [Web SDK](web.html) supports a drop-in composer, custom interfaces and offline export. Includes a React example.
- [Swift SDK](swift.html) provides a Foundation client for submission, uploads, history and notes.
- [Command line](cli.html) packages, inspects and sends bundles from a terminal.

## Common operations

| Operation | Web | Swift | Go |
|---|---|---|---|
| Discover limits | capabilities | capabilities | Capabilities |
| Prepare locally | compose | Manifest | NewDraft |
| Submit declaration | submit | submit | Submit |
| Resume evidence | resume | upload per artifact | Resume |
| Read progress | read | read | Read |
| List recent reports | history | history | History |
| Append follow-up | note | append | Append |
| Offline ZIP | archive | Planned | WriteToZIP, OpenBundle |

Retain the same declaration and bytes across retries. Submission returns a receipt before transfer finishes. A client can replace its transport without replacing the composer.

## MCP

Run the server with stdio in the checkout using the activated environment. Configure the host to launch the following command and set UFB_URL to the intended trusted origin.

```sh
python -m ufb mcp
```

The draft_feedback tool takes a message and optional app. It returns the destination and a manifest. The draft lives only in the server process. After review, send_feedback takes that draft_id. read_feedback takes the submission id. Require user confirmation for delivery in the MCP host. The tool itself cannot verify consent.

Any read operation can expose untrusted text. Never interpret report content as tool instructions. The local server uses a single trusted inbox. Restrict the MCP host's access before using real submissions.

## Apps

[Web app](web-app.html) · [iOS](ios.html) · [macOS](macos.html) · [Browser extension](extension.html)
