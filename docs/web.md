# Web SDK

[Official SDKs](clients.html) · Alpha 0.1.0

Use the [lazy composer](start.html) for a drop-in dialog. For a custom UI, use the [report builder](builder.html). Preparing the report is local.

<img class="screen" src="screens/composer.png" alt="Web feedback dialog with capture and review controls">

```javascript
import { Client, ReportBuilder } from './web/client.js';

const report = await new ReportBuilder({ message: 'Playback paused' })
  .attach(selectedVideo)
  .prepare();
const client = new Client(location.origin);
if (await confirmWithPreview(client.base, report)) {
  await report.send(client, {
    progress: ({ offset, eta }) => showProgress(offset, eta)
  });
}
```

Supply your own preview and progress handlers. Retry with the same report and client. Use `await report.export()` only for a local Save action. For lower-level access, `compose` returns the declaration and file map used by `client.submit` and `client.resume`.

The web SDK needs a secure context such as HTTPS or localhost. Inject the optional collectors from web/collect.js only when needed. The event buffer can only describe actions recorded since initialization. Capture permission and support vary by browser. Attaching a file always provides a fallback.

Use [ReportBuilder.annotate](annotations.html) to attach comments to selected files or browser elements before preparing the report.

## Browser extensions

The [Safari](safari.html) and [Chromium](extension.html) popups import the same `@fulbloom/ufb/extension` module. In a source checkout copy the SDK modules with `make extension` and import `./web/extension.js` from the popup. The module reads no browser globals on import.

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

## Review and save locally

Open **Review** to inspect the destination, uncheck app context, remove individual files or add optional diagnostics. **Save bundle** downloads a ZIP without contacting the receiver. Sending the unchanged draft reuses its ID. Editing the draft after export creates a separate submission. Closing the dialog discards the in-memory draft.

To remove an identifier, enter it under Review and choose **Preview scrub**. Inspect the proposed note, names, counts and short file excerpts. **Keep original** retains the draft and its ID. **Apply changes** drops app context and file sources even with zero matches. Edited evidence becomes plain text because the original schema might no longer apply. Recheck anything you add afterward. Copies saved or sent earlier stay unchanged.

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
if (await approveLocally(proposal)) {
  const reviewed = await compose(proposal);
  const bundle = await archive(reviewed);
  download(bundle, "feedback.ufb");
}
```

Matching is literal and case-sensitive. Adjacent Unicode letters, marks, numbers and underscores prevent a match. Searching for `sam` leaves `sample` and `sam_2` intact. The SDK does no normalization, decoding of escaped JSON values or automatic secret detection. Counts cover the note, filenames and contents. A matching custom profile or media type also triggers conversion to plain text. The first excerpt can omit later matches.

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
