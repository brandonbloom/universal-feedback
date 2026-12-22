# Web SDK

[Official SDKs](clients.html) · Alpha 0.1.0

The Web SDK supports both [embedded and standalone feedback](model.html#feedback-entry). The difference is who provides the composer. See [what loads when](#sizes) for the cost of adding a Feedback button.

<h2 id="embedding">Embedding</h2>

Try [Little List](demo.html), then [open its source](https://github.com/brandonbloom/universal-feedback/tree/main/web/examples/little-list). Add a task and open the feedback form. Under **Suggested**, choose **+** beside **Activity log** to include the action without the task text. The hosted example saves bundles offline. Run the example locally to send a report and check **Sent**.

The **Feedback** button on these docs opens the site’s embedded composer. Use `present` to add the same on-demand dialog to your site, or use the [report builder](builder.html) for a custom UI. Preparing the report is local.

<img class="screen" src="screens/composer.png" alt="Web feedback draft with a subject field and a selected passage ready to include or exclude">

```javascript
import { present } from "./web/embed.js";

feedbackButton.onclick = () => present({
  app: "Reader",
  component: "Player",
  reportingApp: "Reader",
  reportingAppVersion: "1.2.0",
  message: "Playback paused",
  subject: "Playback paused after enabling captions",
  subjectSource: "generated"
});
```

Set `app` and `component` to identify what the report concerns. Set `reportingApp` and `reportingAppVersion` together to identify the software preparing the report. **Include page details** shows these values together, such as “Reader 1.2.0 / Player”. The composer uses the values you supply and does not automatically add the page URL or title.

A separate tool can use the same dialog as a **standalone composer**. For example, a browser extension reporting on Reader sets `app` to `"Reader"` and `reportingApp` to the extension’s name. Set `separateReportingApp: true` to let people choose **Include app details** and **Include reporting app** independently. This also shows a **To:** line with the destination. Use `standalone: true` to show that line independently of the page details controls.

The embedded composer shows the subject, note, context and attachments. Set `delivery.audience` to `"public"` or `"private"`. A public one shows a warning and asks for confirmation. Use `delivery.notice` to word the warning yourself, such as “This creates a public issue.” Send checks still flag potentially sensitive information for other origins. **Send** delivers that draft directly. Only set `subjectSource` to `"generated"` for an unedited machine suggestion. The composer clears the marker when the reporter changes the subject. **Subject** maps to the optional `subject` field, a single line of up to 120 Unicode scalar values. The SDK does not generate subjects. Include a note, attachment or annotation as well.

<h2 id="sizes">What loads when</h2>

The [example above](#embedding) loads only the entry point and selection helper before the first click. Importing the SDK collects no page content and installs no listeners. The dialog waits for `present()`. Keep dynamic imports split when bundling your site.

To load **zero SDK bytes** before the first click, move the import into the handler. This adds a network round trip on first use. If you need to preserve selected text before the button takes focus, load the selection helper in advance.

```javascript
feedbackButton.onclick = async () => {
  const { present } = await import("./web/embed.js");
  return present({ app: "Reader" });
};
```

The table uses the example with the top-level import.

<!-- embed-sizes -->

Each row counts **additional JavaScript** in this build, starting with an empty cache. First open covers the default dialog. The remaining rows depend on which features you enable or use. The extension check and design suggestions can load alongside the dialog and annotation editor respectively.

Sizes include comments in the published modules. Gzip estimates compress each file separately at level 9. Your site's own code, HTTP headers and feedback data are excluded.

## Comment on media

Choose **Annotate** from an image or video’s menu. Pick a point on an image or pause a video at the moment you want to discuss. For a range, choose **Start range**, move forward and mark the end. Choose **Done** to keep the comments or **Cancel** to leave the draft unchanged. See [Content types](content.html) for other editors and delivery options.

## Match your site

The composer inherits CSS custom properties from the document body. Set both accent colors together so the button label stays readable. Check both system appearances. Omit the properties for the [UFB theme](branding.html).

```css
body {
  --ufb-font: system-ui, sans-serif;
  --ufb-accent: #234e46;
  --ufb-on-accent: white;
}
@media (prefers-color-scheme: dark) {
  body {
    --ufb-accent: #b8e4d8;
    --ufb-on-accent: #16322b;
  }
}
```

## Email drafts

When discovery returns an [email destination](discovery.html#email), show its address and offer **Save email draft**. After Send checks, pass the reviewed bundle and its matching fields to `emailDraft`. The helper returns a local `message/rfc822` Blob with a `feedback.ufb` attachment. The Web SDK accepts bundles up to 16 MiB before encoding. The mail provider may have a smaller limit.

```javascript
import { emailDraft } from "./web/mail.js";

const file = await emailDraft({
  email: destination.email,
  subject: report.subject,
  message: report.text,
  bundle: await report.export()
});
```

Offer the file as a `feedback.eml` download. Keep the draft available. Only the reporter’s mail app can send the email.

<h2 id="visual-feedback">Visual feedback</h2>

Enable page comments on an individual composer. Use `visualFeedback: true` for element and area comments. To add the optional design tools, use the following configuration.

```javascript
await present({
  visualFeedback: { design: true },
  exportOnly: true
});
```

The editor opens when the reporter chooses **Annotate page**. The design tools preview wording, color and spacing locally. Reporters can review the proposed values and remove a suggestion before sending. Opening the editor does not grant screen capture access.

Comments travel in [annotations.json](annotations.html#page-annotations). Saving a bundle preserves the annotations profile. Simple HTTP forms carry the JSON as an ordinary file. Use a resumable destination to preserve the profile on upload.

## Suggest selected text

`present()` checks the page selection before loading the dialog. To capture a selection that the button would clear on focus, call `selectedPageText()` from the embed module on pointer down and pass the result as `selectedText` when opening the draft. Use an empty string to disable the suggestion. The helper skips form fields, editable regions, hidden or private containers marked with `hidden`, `aria-hidden="true"` or `data-ufb-private`, and selections longer than 16,384 UTF-16 code units. It never reads the clipboard.

Choose **+** to attach the passage as `selection.txt` or **×** to leave it out. An undecided suggestion stays out, and **Send** doesn’t stop to ask. A dismissed one moves to the **Add** menu. Applying a scrub keeps included text as a reviewed attachment and discards the original suggestion.

<h2 id="suggestions">Suggest your own files</h2>

```javascript
await present({
  suggestions: [{
    label: "Player log",
    why: "Shows why playback stopped. It lists the titles you watched.",
    important: true,
    collect: () => ({ file: new File([log], "player.log", { type: "text/plain" }) })
  }]
});
```

`collect` runs only when the person includes the file or asks to see it. Use `file` instead if you already have it. With `important: true`, **Send** asks once if the person hasn’t decided. They can look at the file, include it or send without it. Use this for something that would help a lot but might be private.

<h2 id="narrative">Pictures between paragraphs</h2>

People can write before, between and after pictures. Pasting or attaching one picture puts it after the line with the cursor. Use its menu to move it up, down or to the gallery, or drag it. To open a draft with a screenshot the person just asked for, place it in the message.

```javascript
await present({ message: ["", { file: screenshot }] });
```

`ReportBuilder` accepts the same list. Attach the files too. The prepared `message` [refers to them by ID](bundle.html#placed-media), and `text` has filenames instead, for forms and email.

<h2 id="form">Ask for details</h2>

Ask only for what you need. Every answer is optional.

```javascript
await present({
  form: [{
    label: "Where it happened",
    fields: [
      { name: "platform", label: "Platform", options: ["web", "ios"] },
      { name: "browser", label: "Browser", when: { platform: ["web"] } },
      { name: "version", label: "Version", value: "2.4" }
    ]
  }]
});
```

- `when` shows a field or group only for the listed answers. It can use `app` and fields earlier in the form.
- `value` supplies an answer you already know. The composer also fills in `platform` and `browser` if you ask for them. These known answers collapse into one line that people can open, change or leave out.
- `multiline`, `options`, `why` and `important` work as their names suggest. `file` lists media types and asks for a file. Offer one by giving a suggestion the same `name`.

Answers travel in a `details.json` attachment with the profile `details`. It holds one flat object of names and text.

## Add Send checks

Pass local [advisory rules](discovery.html#send-checks) to the composer. The dialog labels these warnings **App**. Checks run locally against the outgoing message and attachment types, without reading files or contacting a site.

```javascript
await present({
  sendChecks: [{
    id: "layout-image",
    whenContains: "layout",
    ifMissing: "image",
    message: "Would a screenshot help explain the layout issue?"
  }]
});
```

For a custom UI, import `evaluateSendChecks` from `./web/discovery.js`. After an explicit destination lookup, call `evaluateSendChecks(message, types, localChecks, site.sendChecks)`. Display the findings as plain text with their source alongside built-in warnings. Discard the destination rules when the user changes sites.

## Build a custom draft

Show a **To:** line in standalone tools. Keep public visibility and privacy warnings visible in either mode. Prepare the report when the user chooses Send. Retain that prepared report for retry. Disable editing while sending to keep the visible draft in sync.

```javascript
import { Client, ReportBuilder } from "./web/client.js";

const client = new Client(location.origin);
const draft = new ReportBuilder({ message: "Playback paused" });
draft.attach(selectedVideo);
let prepared;

async function send() {
  prepared ??= await draft.prepare();
  await prepared.send(client, {
    progress: ({ offset, eta }) => showProgress(offset, eta)
  });
}
```

Supply your own progress handler. Discard the prepared report after any edit or successful delivery. For local export, call `await prepared.export()` after preparing the draft. For lower-level access, `compose` returns the declaration and file map used by `client.submit` and `client.resume`.

The web SDK needs a secure context such as HTTPS or localhost. Inject the optional collectors from web/collect.js only when needed. The event buffer can only describe actions recorded since initialization. Capture permission and support vary by browser. Attaching a file always provides a fallback.

Use [ReportBuilder.annotate](annotations.html) to attach comments to selected files or browser elements before preparing the report.

## Browser extensions

Starting a report in the extension popup is **standalone feedback**. Sharing a tab screenshot with the site’s embedded composer is still **embedded feedback**. The extension supplies evidence while the site keeps the draft.

The [Safari](safari.html) and [Chromium](extension.html) popups import the same `@fulbloom/ufb/extension` module. See the [web contributor guide](contribute-web.html) for the source layout and build steps. The module reads no browser globals on import.

```javascript
import { captureVisibleTab, maskScreenshot, tabBundle } from "@fulbloom/ufb/extension";

const tabs = (globalThis.browser ?? globalThis.chrome).tabs;
const canvas = document.querySelector("canvas");

capture.onclick = async () => {
  await captureVisibleTab(tabs, canvas);
};

mask.onclick = () => {
  maskScreenshot(canvas, { left: 0, top: 0, right: 1, bottom: 0.1 });
};

save.onclick = async () => {
  const blob = await tabBundle({ message: note.value, canvas });
  download(blob, "feedback.ufb");
};
```

Supply your own controls and download handler. Request capture only on user action and use a dedicated canvas. The example masks the top tenth of the image. Mask coordinates range from zero to one and round outwards to bitmap pixels. The SDK exports only the reviewed pixels as a fresh PNG. If capture fails or the user removes the screenshot, omit `canvas` to save a note alone. Export adds no page address or history and sends no network requests.

## Edit and save locally

Choose **Add → Attach** or drop one or more files onto the open draft. Check the previews and filenames. Use **Remove** to leave a file out. Dropping files never sends the report.

Choose **Record screen** and pick a tab, window or display offered by the browser. **Stop recording** adds the silent clip to the draft. **Cancel** discards it. Recording stops after 30 seconds. If the browser does not support recording, attach an existing file.

Clear **Include page details** to omit the app, component, reporting app and version. You can also remove individual files or add optional diagnostics. Paste a PNG, JPEG, GIF or WebP image into the message to attach it. Select an image or choose **Enlarge video** to inspect a larger preview. Press Escape to return to the draft.

Open **More actions** beside **Send** and choose **Save bundle** to download a ZIP without contacting the receiver. In export-only mode, **Save bundle** is the primary button. Sending the unchanged draft reuses its ID. Editing the draft after export creates a separate submission.

The confirmation closes after three seconds. In **Feedback #1 sent**, choose **#1** to review your sent message and attachment names and copy the short or full reference. Choose **Done** to close it. When the destination supplies no reference, **Your copy** shows the report ID. The destination may not retain this ID.

The number counts successful sends on this site in this tab. For follow-up, use the reference inside the confirmation. The composer stores only the counter in session storage. If storage is unavailable, reloading the page resets the count.

Click outside the dialog, press Escape or choose **Cancel** to close it. If you have unsent feedback, choose **Keep draft open** to continue editing or save a bundle. **Discard** deletes the draft from memory. The embedded composer never saves drafts in browser storage.

After adding text or an attachment, expand **Privacy controls**. For a draft with page annotations, review the comments and locations separately and remove the annotations before using the scrubber. To remove an identifier, enter it in **Identifier to remove** and choose **Preview scrub**. Inspect the proposed subject, note, names, counts and short file excerpts. **Keep original** retains the draft and its ID. **Apply changes** drops app details and file sources even with zero matches. Edited evidence becomes plain text because the original schema might no longer apply. Recheck anything you add afterward. Copies saved or sent earlier stay unchanged.

For a custom UI, scrub the editable input before hashing. Render previews as text and keep them local.

```javascript
import { scrub } from "./web/privacy.js";
import { compose } from "./web/client.js";
import { archive } from "./web/archive.js";

const proposal = await scrub({
  message: "Pause failed for sam",
  files: [{ file: selectedLog }]
}, "sam");

// Your UI can pair proposal.changes[i].excerpt with proposal.files[i].
if (await applyChanges(proposal)) {
  const reviewed = await compose(proposal);
  const bundle = await archive(reviewed);
  download(bundle, "feedback.ufb");
}
```

Matching is literal and case-sensitive. Adjacent Unicode letters, marks, numbers and underscores prevent a match. Searching for `sam` leaves `sample` and `sam_2` intact. The SDK does no normalization, decoding of escaped JSON values or automatic secret detection. Counts cover the subject, note, filenames and contents. Editing a generated subject through scrubbing clears its origin marker. A matching custom profile or media type also triggers conversion to plain text. The first excerpt can omit later matches.

Scrubbing requires UTF-8 text or JSON with a recognized media type, no NUL characters and at most 4 MiB per file. One unsupported file stops the whole preview. Remove it or clear the identifier to keep the original. Check pixels, audio and embedded metadata separately. The SDK cannot retract disclosed copies.

## Optional collectors

```javascript
import { breadcrumbs, outline, viewport } from "./web/collect.js";
import { present } from "./web/embed.js";

// Record only permitted, fixed event names.
const events = breadcrumbs(25);
events.record("Pause requested");

feedbackButton.onclick = () => present({
  collectors: [
    { label: "Recent actions", collect: events.snapshot() },
    { label: "Window size and time", collect: viewport },
    { label: "Page outline", collect: () => outline(player) }
  ]
});
```

The snapshot freezes the last events when feedback opens. The reporter chooses each attachment separately. The viewport collector reads dimensions in CSS pixels and the capture time. Only mark safe leaf elements with `data-ufb-share`. Mark private containers with `data-ufb-private`. CSS visibility alone does not exclude text.

Custom collectors return one file descriptor, synchronously or by promise. The composer accepts up to 4 MiB per collector and ignores results after five seconds, preview, export, send or dismissal. Providers must bound their own work because ignoring a result does not cancel it. Manual attachments still use the bundle limits of 16 files and 128 MiB total.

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

<h2 id="sender">Who sent the report?</h2>

For a signed-in site, use your existing session. Serve the UFB routes under the same HTTPS origin as the page. The server must validate the session and CSRF token, check the user's access on each operation and associate the authenticated account with the receipt on first acceptance. Keep account IDs, cookies and tokens out of the exported bundle. Never accept a caller's claim to be verified.

```javascript
import { Client } from "./web/client.js";
import { present } from "./web/embed.js";

const client = Client.forPageSession(() =>
  document.querySelector('meta[name="csrf-token"]')?.content
);
feedbackButton.onclick = () => present({ client, app: "Reader" });
```

The host supplies the token. The SDK reads it on each write, sends it in `X-CSRF-Token` and refuses redirects and cross-origin requests. If the session expires, sign in again before retrying. Keep anonymous delivery separate. A discovered destination never inherits this session.

For a personal development machine, the [Go receiver](receiver.html) can assume a local browser belongs to the operator without requiring sign-in. This explicit development setting lets the agent process the screened message. It does not verify a real account. Leave it off for shared or public sites.

<h2 id="new-format">The new report format</h2>

Two modules write and send reports as the [sink spec](sink.html) describes. The composer, Studio and the extension still use the older bundle and `client.js`, and move over next. Use these modules for new code.

```js
import { findSite, sendReport } from "@fulbloom/ufb/sink";
import { writeReport } from "@fulbloom/ufb/report";

const report = await writeReport({
  message: ["The board went blank.", { file: screenshot }, "Reloading helps."],
  fields: { subject: "Blank board", app: "Corkboard", version: "2.4" },
  files: [screenshot, log],
});
const site = await findSite(location.origin);
// Show the message, the paths in report.files, site.name, site.send.url and site.audience first.
const { ref, page } = await sendReport(site, report);
```

- `writeReport` keeps each file's own name and returns the path it got in `report.files`. `data` holds files that answer a named request, such as `{"system.json": blob}`.
- `packReport(report)` returns the file to save: Markdown alone, or a ZIP if there are other files. `readReport(blob)` opens either one and checks it. It loads a YAML parser only then.
- `sendReport` sends no cookies. Pass `transport`, a function like `fetch`, to use your own site's session. If the report is larger than the site accepts and the site takes files later, they follow the message. Sending the same report again finishes an interrupted one.
- A refusal throws `RefusedReport` with the `status` and the receiver's own `detail`. Show that as plain text.
- For a [tracker](tracker.html), `readTracked`, `listTracked`, `replyTracked` and `removeTracked` follow up on a report.
