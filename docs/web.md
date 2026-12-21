# Web SDK

[SDKs and tools](clients.html) · Alpha 0.1.0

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
