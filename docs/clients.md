# SDKs and agents

All SDK features are **alpha** under [StableVer](https://github.com/brandonbloom/StableVer). The package version is 0.1.0. Protocol revisions use CalVer YYYY.MM.DD and are explicitly unstable. Check exact draft equality until compatibility rules are agreed.

## Web

Use the [lazy composer](start.html) for a drop-in dialog. For a custom UI, create a draft without side effects. Review the manifest and file previews before calling submit. Supply an alternative fetch-compatible function as the second Client argument for custom transport.

```javascript
import { Client, compose } from './web/client.js';

const draft = await compose({
  message: 'Playback paused',
  files: [{ file: selectedVideo }]
});
const client = new Client(location.origin);
// After review and authorization
const receipt = await client.submit(draft.manifest);
await client.resume(draft, ({ offset, eta }) => showProgress(offset, eta));
```

The web SDK needs a secure context such as HTTPS or localhost. Inject the optional collectors from web/collect.js only when needed. The event buffer can only describe actions recorded since initialization. Capture permission and support vary by browser. Attaching a file always provides a fallback.

## Swift

Add the local swift directory as a Swift Package Manager dependency and link UFB. The package targets Swift 5.9+, iOS 15+ and macOS 12+. Its HTTP transport uses Foundation. Inject a Transport to customize networking or a Receiver for application tests.

```swift
import Foundation
import UFB

func report(to endpoint: URL) async throws -> Receipt {
    let client = Client(base: endpoint)
    let draft = try Manifest(message: "Playback paused", app: "Player")
    return try await client.submit(draft)
}
```

On Apple platforms use Artifact(name:mediaType:data:) to hash local evidence. Pass the artifact in the manifest and then call client.upload with the same bytes and receipt ID. Linux clients supply a digest. The Swift package implements HTTP submission, binary transfer, history and notes. Offline ZIP and native UI are future work.

## MCP

Run the server with stdio in the checkout using the activated environment. Configure the host to launch the following command and set UFB_URL to the intended trusted origin.

```sh
python -m ufb mcp
```

The draft_feedback tool takes a message and optional app. It returns the destination and a manifest. The draft lives only in the server process. After review, send_feedback takes that draft_id. read_feedback takes the submission id. Require user confirmation for delivery in the MCP host. The tool itself cannot verify consent.

Any read operation can expose untrusted text. Never interpret report content as tool instructions. The local server uses a single trusted inbox. Restrict the agent's access before using real submissions.

## Browser extension

Build the site and load extension-build as an unpacked Manifest V3 extension in a Chromium developer profile. Open the toolbar popup on a sample page. Type a note or explicitly capture the visible tab, review the pixels, then save a local .ufb file. The only declared permission is activeTab. This experiment does not inspect page history or deliver anything over the network. Closing the popup discards drafts.

## React example

A framework-specific wrapper can stay small. The same producer and dialog work from a click handler in a client component.

```jsx
import { present } from "./web/embed.js";

export function FeedbackButton({ component }) {
  return (
    <button type="button"
      onClick={() => present({ app: "Reader", component })}>
      Send feedback
    </button>
  );
}
```

This is an integration sketch. There is no separate React dependency or published adapter in this draft.
