# Report builder

A reporter types a sentence, adds a screenshot, then removes a log. The app should be able to send exactly that selection without creating a file on disk. The builder is the interface between that UI and the SDK.

## Common operations

| Operation | What the app supplies | What the SDK does |
|---|---|---|
| Start | Optional message and app context | Keep an editable local draft. |
| Attach or remove | A file or collector result | Keep the selection local. Preserve display names, media types and optional profiles. |
| Prepare | The finished selection | Snapshot the message and files for preview. Require some text or at least one file. |
| Send | A reviewed destination and permission to send | Use the selected [delivery method](delivery.html). Report acceptance and remaining work separately when supported. |
| Retry | The same prepared report and destination | Reuse retry state where supported. Warn before repeating an ambiguous, non-idempotent send. |
| Export | A local save location | Write a complete [bundle](bundle.html) for offline use. This operation never sends. |

These are shared responsibilities. The [official SDKs](clients.html) expose different language APIs. A form sender can let the destination assign IDs and compute digests. A resumable sender may need to prepare them locally. Neither path requires ZIP or YAML.

## Example with a custom Web UI

```javascript
import { Client, ReportBuilder } from './web/client.js';

const builder = new ReportBuilder({ message: 'The picture froze' });
if (screenshot) builder.attach(screenshot);
const report = await builder.prepare();
const client = new Client(location.origin);

if (await confirmWithPreview(client.base, report)) {
  await report.send(client, { progress: showProgress });
}
```

The host supplies the preview and progress UI. The [Web SDK](web.html) uses resumable HTTP here. It hashes files during preparation, sends the declaration on approval and uploads any remaining bytes. Call `report.send(client)` again after an interruption. Keep the prepared report to preserve its ID. Calling `prepare()` again creates a separate report.

An offline Save action can call `await report.export()` on that same selection. Editing the builder leaves the prepared report unchanged. Prepare and review a new snapshot to include edits.

When an observation refers to one part of a file, [add an annotation](annotations.html) before preparing the report.

## Building a report at the destination

The [form endpoint](delivery.html#form) builds the report in one request. A possible extension for live capture would let a sender open a private draft, append evidence as it becomes available, then finalize or discard it. That would move hashing and inventory construction to the receiver even for large recordings. It would also require consent before the first byte leaves the device, limits on unfinished drafts and expiry rules. This staged API is a proposal. The resumable HTTP method requires finished files.
