# Web SDK

[Official SDKs](clients.html) · Alpha 0.3.1

The Web SDK supports both [embedded and standalone feedback](model.html#feedback-entry). The difference is who provides the composer. See [what loads when](#sizes) for the cost of adding a Feedback button.

<h2 id="install">Install</h2>

```sh
npm install --save-exact https://github.com/brandonbloom/universal-feedback/releases/download/web-v0.3.1/fulbloom-ufb-0.3.1.tgz
```

Each [release](https://github.com/brandonbloom/universal-feedback/releases) has one version, which never changes. The package isn't on the npm registry yet. Any alpha version can change the API, so read the [changelog](changelog.html) before you move to a newer one.

Import `@fulbloom/ufb`, or a part of it such as `@fulbloom/ufb/report`. The examples below import the same files from a `web` folder. Without a bundler, serve the package's `.js` files, including `vendor`, from your own site. Copy them from `node_modules` when you build, so the version stays in one place.

<h2 id="embedding">Embedding</h2>

Try [Little List](demo.html), then [open its source](https://github.com/brandonbloom/universal-feedback/tree/main/web/examples/little-list). Add a task and open the feedback form. Under **Suggested**, choose **+** beside **Activity log** to include the action without the task text. The hosted example saves a copy to your device. Run the example locally to send a report and check **Sent**.

The **Feedback** button on these docs opens the site’s embedded composer. Use `present` to add the same on-demand dialog to your site, or [build your own composer](#custom). Preparing the report is local.

<img class="screen" src="screens/composer.png" alt="Web feedback draft with a subject field and a selected passage ready to include or exclude">

```javascript
import { present } from "./web/embed.js";

feedbackButton.onclick = () => present({
  fields: { app: "Reader", version: "1.2.0", component: "Player" },
  message: "Playback paused",
  subject: "Playback paused after enabling captions",
  subjectSource: "generated"
});
```

Reports go to `/feedback` on your own site, in the format the [sink spec](sink.html) describes. A few lines of server code are enough to take them.

`fields` holds what you already know. Use the spec's names where one fits and your own otherwise. You already know what your own site sends, so the form lists them under **Privacy controls**, where people can leave them out. A `standalone` form shows them in the draft, beside **App details**. It never adds the page's address or title by itself.

Set `subjectSource` to `"generated"` if software suggested the subject. The composer marks it until the person edits it. The mark isn't sent.

<h2 id="delivery">Choose where reports go</h2>

```javascript
present({ delivery: { url: "/support/feedback", visibility: "private" } });
present({ delivery: { email: "feedback@example.org" } });
present({ delivery: { github: "example/board", visibility: "public" } });
```

| Option | Effect |
| --- | --- |
| `url` | Takes the report. The default is `/feedback`. |
| `email` | [Writes an email](#email) instead, if you have nowhere to send reports. |
| `github` | [Opens a GitHub issue](#github) in this repository instead. |
| `visibility` | `"public"` or `"private"`. A public one shows a warning and asks before sending. Release 0.1.0 called this `audience`. |
| `security` | Where [security problems](security.html) go instead: an email address or an `https` page. People can then mark a report as one. |
| `from` | The account that the receiver will know, for someone signed in to your site. The form shows it in [From](#from). |
| `notice` | Your own warning, such as “This creates a public issue.” |
| `maxBytes`, `later` | The largest request you accept, and whether files can follow the message. |
| `transport` | A function like `fetch`, to [use your site's session](#sender). |
| `send` | Replaces sending altogether. It gets the report and returns a promise. |

These match a [site description](sink.html), so you can pass what `findSite` found. A tool that isn't part of the app sets `standalone: true`, which adds a **To** line with the address and who can read reports. It can also set `fields.via` to its own name and version.

Set `exportOnly: true` to offer **Save** without sending.

<h2 id="shake">Shake to give feedback</h2>

On a phone, a shake can open the same form. It's off unless you add it.

It suits an app built from web pages more than an ordinary site, because Safari asks about motion again for each site. An iPhone app that shows your pages in a `WKWebView` can answer for the person, in `webView(_:requestDeviceOrientationAndMotionPermissionFor:initiatedByFrame:decisionHandler:)`. A native app should use the [Swift](swift.html#shake) or [Android](android.html#shake) SDK, which asks nothing.

```javascript
import { shakeToFeedback } from "./web/shake.js";

const openFeedback = () => present({ fields: { app: "Reader" } });
feedbackButton.onclick = openFeedback;

const shake = shakeToFeedback(openFeedback);
allowShakeButton.hidden = await shake.start() !== "ask";
allowShakeButton.onclick = async () => {
  allowShakeButton.hidden = await shake.start() !== "ask";
};
```

An iPhone asks the person before a page can sense motion, and only after a tap. Until then `start` returns `"ask"`, so show a button of your own that calls it again. Android browsers don't ask. The other answers are `"on"`, `"denied"` and `"unavailable"`. A computer without a motion sensor can also say `"on"`.

- Keep the **Feedback** button. Not everyone can shake a phone, and few will guess that they can.
- Let people turn it off, and call `shake.stop()`.
- A shake does nothing while the form is open. On iPhone it also does nothing while someone is typing, because there it means Undo.
- Motion is read only to recognize the shake. It is never kept or added to the report.
- The page needs HTTPS. Inside a frame from another site, it also needs `allow="accelerometer; gyroscope"` on the frame.

<h2 id="sizes">What loads when</h2>

The [example above](#embedding) loads only the entry point and selection helper before the first click. Importing the SDK collects no page content and installs no listeners. The dialog waits for `present()`. Keep dynamic imports split when bundling your site.

To load **zero SDK bytes** before the first click, move the import into the handler. This adds a network round trip on first use. If you need to preserve selected text before the button takes focus, load the selection helper in advance.

```javascript
feedbackButton.onclick = async () => {
  const { present } = await import("./web/embed.js");
  return present({ fields: { app: "Reader" } });
};
```

The table uses the example with the top-level import.

<!-- embed-sizes -->

Each row counts **additional JavaScript** in this build, starting with an empty cache. First open covers the default dialog. The remaining rows depend on which features you enable or use. The extension check and design suggestions can load alongside the dialog and annotation editor respectively.

Sizes include comments in the published modules. Gzip estimates compress each file separately at level 9. Your site's own code, HTTP headers and feedback data are excluded.

## Comment on media

Choose **Annotate** from an image or video’s menu. Pick a point on an image or pause a video at the moment you want to discuss. For a range, choose **Start range**, move forward and mark the end. Choose **Done** to keep the comments or **Cancel** to leave the draft unchanged. See [Content types](content.html) for other editors and delivery options.

## Match your site

The composer inherits CSS custom properties from the document body. Set both accent colors together so the button label stays readable. The form is dark or light as the system is, unless your page’s `color-scheme` is only `dark` or only `light`. Omit the properties for the [UFB theme](branding.html).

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

Keys typed in the form don’t reach your page’s own shortcuts. A listener that captures still sees them, with the form’s element, `[data-ufb-composer]`, as their target. Have it ignore those.

<h2 id="from">Say who it's from</h2>

The form asks nobody for a name. Anyone who wants to give one can choose **From** in the **+** menu, then type a name or choose **Anonymous**. The report carries it as `from`, and nothing proves it.

If your site already knows who is writing, say so. The form then shows the account, and doesn't offer **Anonymous**, because you would know anyway.

```js
present({ delivery: { from: account.email } });
```

This only shows the account. To know it for certain, take it from [your own session](#custom) on the server. The form also shows **From** if `fields.from` suggests a name.

<h2 id="email">Send by email</h2>

Anyone can get feedback by email, whether or not they know about UFB. The person's own mail app sends it.

```javascript
import { openEmail } from "./web/mail.js";

status.textContent = await openEmail({ to: "sam@example.org", report });
```

Call it from a click. A short message without files opens the mail app directly. Otherwise the browser downloads `feedback.eml`, a draft with the files attached under their own names. Some mail apps can't open one, so the returned text says which files to attach by hand.

The email reads like one a person wrote. App details follow the message as plain lines, and comments on pictures become text. Pass `signature` to end it with text of your own, such as a line that says how it was made.

<h2 id="github">Open a GitHub issue</h2>

An open source project can take feedback as issues, with no server of its own. This site does.

```javascript
present({
  delivery: {
    github: "example/board",
    visibility: "public",
    security: "https://github.com/example/board/security/advisories/new",
  },
});
```

**Open issue** opens GitHub’s form with the subject, message and app details filled in. The person needs a GitHub account and submits the issue there, so nothing is public before that. UFB never signs in to GitHub or asks for access.

A link can’t carry files. The browser downloads them, and the form says which ones to add to the issue. If the message is too long for a link, the form copies it for the person to paste.

To do the same from your own form, call `openIssue({ repository, report })` from a click. It returns what to tell the person.

<h2 id="checks">What the form asks at Send</h2>

A likely password or key is underlined while the person writes. **Remove** puts a black bar in its place, and the report says `[removed]`. **Keep** leaves it alone. Photos and videos leave out where they were taken. A small bar on the picture says so and can put the location back. The report gets a copy, so the picture itself stays as it was.

**Send** asks only what the person has to settle, in one panel:

- Anyone can read the report, because `delivery.visibility` is `"public"`.
- The message mentions a screenshot, video or attachment that isn’t there.
- The text or a text file still holds a likely password or key. In a report that others can read, an email address or card number counts too.
- An important [suggestion](#suggestions) or [field](#form) has no answer.

The form remembers none of these answers, because it belongs to your site. The [extension](extension.html#settings) and [web app](web-app.html#settings) do. The checks run on the device and can miss things.

<h2 id="visual-feedback">Visual feedback</h2>

Enable page comments on an individual composer. Use `visualFeedback: true` for element and area comments. To add the optional design tools, use the following configuration.

```javascript
await present({
  visualFeedback: { design: true },
  exportOnly: true
});
```

The editor opens when the reporter chooses **Annotate page**, beside the camera. The design tools preview wording, color and spacing locally. Reporters can review the proposed values and remove a suggestion before sending. Opening the editor does not grant screen capture access.

Comments travel in the report as [data/annotations.json](annotations.html).

## Suggest selected text

`present()` checks the page selection before loading the dialog. To capture a selection that the button would clear on focus, call `selectedPageText()` from the embed module on pointer down and pass the result as `selectedText` when opening the draft. Use an empty string to disable the suggestion. The helper skips form fields, editable regions, hidden or private containers marked with `hidden`, `aria-hidden="true"` or `data-ufb-private`, and selections longer than 16,384 UTF-16 code units. It never reads the clipboard.

Choose **+** to attach the passage as `selection.txt` or **×** to leave it out. An undecided suggestion stays out, and **Send** doesn’t stop to ask. A dismissed one moves to the **+** menu beside **Send**. Applying a scrub keeps included text as a reviewed attachment and discards the original suggestion.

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

`writeReport` accepts the same list. In the report, the message refers to each picture as an ordinary Markdown image. An email has the filename there instead.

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
- A field with `important: true` is in the draft from the start. Others are added from the row beside **Send**, where the first two are buttons on a wide screen and the rest are in the **+** menu.
- `multiline`, `options` and `why` work as their names suggest. `file` lists media types and asks for a file. Offer one by giving a suggestion the same `name`.

Answers travel as fields of the report, beside the ones you supply. A file is saved as `data/` with the field's name. A [site description](sink.html) can hold the same form, so tools that find your site can ask the same questions.

<h2 id="custom">Build your own composer</h2>

Keep the destination, message, files and warnings in one place. Send exactly what the person sees there, and only when they choose **Send**.

```javascript
import { findSite, sendReport } from "./web/sink.js";
import { packReport, writeReport } from "./web/report.js";

const report = await writeReport({
  message: ["The board went blank.", { file: screenshot }, "Reloading helps."],
  fields: { subject: "Blank board", app: "Corkboard", version: "2.4" },
  files: [screenshot, log],
});
const site = await findSite(location.origin);
// Show the message, the paths in report.files, site.name, site.send.url and site.visibility first.
const { ref, page } = await sendReport(site, report);
```

- `writeReport` keeps each file's own name and returns the path it got in `report.files`. `data` holds other information by name, such as `{"system.json": blob}`.
- `packReport(report)` returns the file to save: Markdown alone, or a ZIP if there are other files. `readReport(blob)` opens either one and checks it. It loads a YAML parser only then.
- **Keep the report for a retry.** Sending the same one again is safe and finishes an interrupted one. After an edit, write a new one.
- `sendReport` sends no cookies. If the report is larger than the site accepts and the site takes files later, they follow the message.
- A refusal throws `RefusedReport` with the `status` and the receiver's own `detail`. Show that as plain text.
- For a [tracker](tracker.html), `readTracked`, `listTracked`, `replyTracked` and `removeTracked` follow up on a report.

Give an optional suggestion three states: undecided, included and left out. Undecided ones stay out. Ask once at **Send** only for something that is important, missing from the draft or surprising about where it goes. Never block sending on a suggestion.

The web SDK needs a secure context such as HTTPS or localhost. The event buffer can only describe actions recorded since initialization. Capture permission and support vary by browser. Attaching a file always provides a fallback.

## Browser extension

Starting a report in the extension popup is **standalone feedback**. Sharing a tab screenshot with the site’s embedded composer is still **embedded feedback**. The extension supplies evidence while the site keeps the draft.

The [extension](extension.html) popup imports the `@fulbloom/ufb/extension` module in every browser. See the [web contributor guide](contribute-web.html) for the source layout and build steps. The module reads no browser globals on import.

```javascript
import { captureVisibleTab, maskScreenshot } from "@fulbloom/ufb/extension";
import { writeReport, packReport } from "@fulbloom/ufb/report";

const tabs = (globalThis.browser ?? globalThis.chrome).tabs;
const canvas = document.querySelector("canvas");

capture.onclick = async () => {
  await captureVisibleTab(tabs, canvas);
};

mask.onclick = () => {
  maskScreenshot(canvas, { left: 0, top: 0, right: 1, bottom: 0.1 });
};

save.onclick = async () => {
  const png = await new Promise(resolve => canvas.toBlob(resolve));
  const picture = new File([png], "screenshot.png", { type: "image/png" });
  download(await packReport(await writeReport({ message: note.value, files: [picture] })), "feedback.ufb");
};
```

Supply your own controls and download handler. Request capture only on user action and use a dedicated canvas. The example masks the top tenth of the image. Mask coordinates range from zero to one and round outwards to bitmap pixels.

## Edit and save locally

Choose the paperclip or drop one or more files onto the open draft. Check the previews and filenames. Use **Remove** to leave a file out. Dropping files never sends the report.

Choose the camera, then **Record screen**, and pick a tab, window or display offered by the browser. **Stop recording** adds the silent clip to the draft. **Cancel** discards it. Recording stops after 30 seconds. If the browser does not support recording, attach an existing file.

Open **Privacy controls** to see the app details, and clear **App details** to leave them out. You can also remove individual files or add optional diagnostics. Paste a PNG, JPEG, GIF or WebP image into the message to attach it. Select an image or choose **Enlarge video** to inspect a larger preview. Press Escape to return to the draft.

Open **More actions** beside **Send** and choose **Save a copy** to download the report without sending it. It is a Markdown file, or a `.ufb` ZIP if there are other files. Sending the unchanged draft keeps its ID. After an edit, it is a separate report.

The confirmation closes after three seconds. In **Feedback #1 sent**, choose **#1** to review your sent message and attachment names and copy the short or full reference. Choose **Done** to close it. When the destination supplies no reference, **Your copy** shows the report ID. The destination may not retain this ID.

The number counts successful sends on this site in this tab. For follow-up, use the reference inside the confirmation. The count is in session storage. If storage is unavailable, reloading the page resets the count.

After adding text or an attachment, expand **Privacy controls** to scrub it. For a draft with page annotations, review the comments and locations separately and remove the annotations before using the scrubber. To remove an identifier, enter it in **Identifier to remove** and choose **Preview scrub**. Inspect the proposed subject, note, names, counts and short file excerpts. **Keep original** retains the draft and its ID. **Apply changes** drops app details even with zero matches. An edited file becomes plain text because it might not fit its format any more. Recheck anything you add afterward. Copies saved or sent earlier stay unchanged.

For a custom UI, scrub the draft before writing the report. Render previews as text and keep them local.

```javascript
import { scrub } from "./web/privacy.js";
import { packReport, writeReport } from "./web/report.js";

const proposal = await scrub({
  message: "Pause failed for sam",
  files: [{ file: selectedLog }]
}, "sam");

// Your UI can pair proposal.changes[i].excerpt with proposal.files[i].
if (await applyChanges(proposal)) {
  const { message, subject, files } = proposal;
  const report = await writeReport({ message, fields: { subject }, files: files.map(({ file }) => file) });
  download(await packReport(report), "feedback.ufb");
}
```

Matching is literal and case-sensitive. Adjacent Unicode letters, marks, numbers and underscores prevent a match. Searching for `sam` leaves `sample` and `sam_2` intact. The SDK does no normalization, decoding of escaped JSON values or automatic secret detection. Counts cover the subject, note, filenames and contents. Editing a generated subject through scrubbing clears its origin marker. The first excerpt can omit later matches.

Scrubbing requires UTF-8 text or JSON with a recognized media type, no NUL characters and at most 4 MiB per file. One unsupported file stops the whole preview. Remove it or clear the identifier to keep the original. Check pixels, audio and embedded metadata separately. The SDK cannot retract disclosed copies.

<h2 id="drafts">Drafts save themselves</h2>

The form saves the draft in the site’s own browser storage as the person writes, with its files. Closing the form keeps it, and opening the form again within 30 days brings it back. Sending removes it, and so does the trash can at the top. There is nothing to set up.

If you open the form with a `message` or `subject`, such as for an error, it brings back only a draft that began with the same ones. A draft that is open in another tab stays there.

Where the browser allows no storage, closing the form asks before it drops the draft.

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

Custom collectors return `{ file }`, directly or by promise. Add a `data` name, such as `log.json`, to put it in the report's `data` folder. The composer accepts up to 4 MiB per collector and ignores results after five seconds, preview, export, send or dismissal. Providers must bound their own work because ignoring a result does not cancel it. A draft holds up to 16 files and 128 MiB.

## React example

A framework-specific wrapper can stay small. The same producer and dialog work from a click handler in a client component.

```jsx
import { present } from "./web/embed.js";

export function FeedbackButton({ component }) {
  return (
    <button type="button"
      onClick={() => present({ fields: { app: "Reader", component } })}>
      Send feedback
    </button>
  );
}
```

This is an integration sketch. There is no separate React dependency or published adapter in this draft.

<h2 id="sender">Who sent the report?</h2>

For a signed-in site, use your existing session. Take reports on the same origin as the page. Your server checks the session and the CSRF token, and stores the account beside the report. Nothing inside a report proves who sent it. Keep account IDs, cookies and tokens out of it.

```javascript
const token = () => document.querySelector('meta[name="csrf-token"]').content;

feedbackButton.onclick = () => present({
  fields: { app: "Reader" },
  delivery: {
    url: "/feedback",
    transport: (url, options) => fetch(url, {
      ...options, credentials: "same-origin",
      headers: { ...options.headers, "X-CSRF-Token": token() }
    })
  }
});
```

If the session has expired, ask the person to sign in again and retry. Never pass this `transport` to a site you found with `findSite`.

For a personal development machine, the [Go receiver](receiver.html) can assume a local browser belongs to the operator without requiring sign-in. This explicit development setting lets the agent process the screened message. It does not verify a real account. Leave it off for shared or public sites.
