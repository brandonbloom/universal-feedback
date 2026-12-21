# Report builder

A reporter types a sentence, adds a screenshot, then removes a log. The app should be able to send exactly that selection without creating a file on disk. The builder is the interface between that UI and the SDK.

## One editable draft

Keep the destination, subject, message, attachments and privacy warnings together. Let the reporter change the selection in place and choose **Send** directly from the draft.

A subject helps people find feedback in history. A client can suggest one on device from the message and show it in an editable field. Let the reporter keep, change or clear it. Send the visible subject with the report. Never wait for a suggestion to enable Send or let a late suggestion overwrite an edit.

Set `subjectSource` to `generated` only for an unchanged AI suggestion. Omit the source after edits and omit both fields when cleared. See the [subject rules](bundle.html#subjects). Include the subject in local [privacy screening](privacy.html) because a summary can repeat private details from the message.

<h2 id="suggestions">Suggestions and Send checks</h2>

Show optional evidence such as selected text or a screenshot in the draft. Give each suggestion three states. An undecided item stays local. **Include** adds it to the outgoing report. **Exclude** leaves it out and dismisses the reminder. When several suggestions are available, offer **Include all** and **Exclude all**.

On Send, combine undecided suggestions, missing attachments and [destination checks](discovery.html#send-checks) in one **Send checks** dialog. **Cancel** returns to the draft. Continuing sends only what the reporter included. Avoid a second prompt when retrying the same prepared report. Saving a draft should never require resolving suggestions.

## Common operations

| Operation | What the app supplies | What the SDK does |
|---|---|---|
| Start | Optional message, subject and app context | Keep an editable local draft. |
| Attach or remove | A file or collector result | Keep the selection local. Preserve display names, media types and optional profiles. |
| Prepare | The finished selection | Snapshot the fields and files locally. Require a message or at least one file. |
| Send | The reporter’s Send action for this draft and destination | Use the selected [delivery method](delivery.html). Report acceptance and remaining work separately when supported. |
| Retry | The same prepared report and destination | Reuse retry state where supported. Warn before repeating an ambiguous, non-idempotent send. |
| Export | A local save location | Write a complete [bundle](bundle.html) for offline use. This operation never sends. |

These are shared responsibilities. The [official SDKs](clients.html) expose different language APIs. A form sender can let the destination assign IDs and compute digests. A resumable sender may need to prepare them locally. Neither path requires ZIP or YAML.

## Example with a custom Web UI

```javascript
import { Client, ReportBuilder } from './web/client.js';

const client = new Client(location.origin);
const builder = new ReportBuilder({ message: 'The picture froze' });
if (screenshot) builder.attach(screenshot);

let report;
subjectInput.oninput = () => {
  report = undefined;
  builder.subject = subjectInput.value.trim() || undefined;
};

async function send() {
  report ??= await builder.prepare();
  return report.send(client, { progress: showProgress });
}
```

The host supplies the controls, updates the builder as the reporter types and calls `send()` on **Send**. Assigning `builder.subject` clears the source automatically. Lock edits and repeated clicks during delivery. The [Web SDK](web.html) hashes files during preparation, sends the declaration and uploads any remaining bytes. After an interruption, retry with the same prepared report to preserve its ID.

For offline Save, prepare the snapshot locally with `report ??= await builder.prepare()`, then call `await report.export()`. Editing the builder leaves the prepared report unchanged. For a changed report, discard the cached snapshot and prepare a new one with a fresh ID.

When an observation refers to one part of a file, [add an annotation](annotations.html) before preparing the report.

## Building a report at the destination

The [form endpoint](delivery.html#form) builds the report in one request. A possible extension for live capture would let a sender open a private draft, append evidence as it becomes available, then finalize or discard it. That would move hashing and inventory construction to the receiver even for large recordings. It would also require consent before the first byte leaves the device, limits on unfinished drafts and expiry rules. This staged API is a proposal. The resumable HTTP method requires finished files.
