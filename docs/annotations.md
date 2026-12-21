# Annotations

An annotation pairs a comment with the thing it refers to. A reporter can point at a label in a screenshot, mark the moment a video freezes, or highlight an echo in a recording. A browser can also preserve which element the reporter selected so an agent can work with the same evidence.

## Storage and delivery

Store comments in a UTF-8 JSON artifact with profile `annotations` and media type `application/json`. A suggested display name is `annotations.json`. Use the [versioned schema](spec/2026.12.20/annotations.schema.json) and the [profile catalog](spec/profiles.json). The usual manifest entry covers its length, digest and ID. No nested fields are added to `feedback.yaml`.

Send the artifact and its targets together through [resumable HTTP](delivery.html#resumable) or export a [bundle](bundle.html). The simple form cannot preserve profile names or references. A reader with no annotation support can retain the file unchanged. A follow-up note on a submission remains a separate operation.

## Browser comment

A user selects the Captions button and tells an agent what went wrong. The browser supplies a frozen screenshot and optional page context. The comment points to the screenshot's artifact ID. Its own ID identifies the comment even if the viewer renumbers its markers.

```json
{
  "$schema": "https://brandonbloom.github.io/universal-feedback/spec/2026.12.20/annotations.schema.json",
  "comments": [
    {
      "id": "ab202d83-c229-4a9f-80b4-cba9b4ccc2fa",
      "comment": "The label hides the selected language.",
      "artifactId": "27305e67-05e3-4e51-9e9d-8b13ce99cfe0",
      "region": {"x": 0.25, "y": 0.6, "width": 0.3, "height": 0.08},
      "page": {
        "url": "https://example.org/player",
        "frame": "top",
        "selector": "button.captions",
        "quote": "Captions",
        "viewport": {"width": 1280, "height": 720, "x": 400, "y": 454}
      }
    }
  ]
}
```

## Target rules

Each file holds 1–256 comments in display order. Give each a unique lowercase UUID and 1–4,096 characters of nonblank plain text. Every comment needs an `artifactId`, a `page`, or both. An artifact ID must name an image, video or audio file in the same report. Use the ID even if several files have identical names. With no region or time the comment applies to the whole file.

| Target | Example | Interpretation |
|---|---|---|
| Image point | `"region": {"x": 0.25, "y": 0.6}` | One quarter across and 60% down. |
| Image rectangle | `"region": {"x": 0.2, "y": 0.1, "width": 0.5, "height": 0.3}` | Top left and size as fractions of the oriented image. |
| Audio or video instant | `"time": {"startMs": 12500}` | At 12.5 seconds from the start of the attached recording. |
| Audio or video range | `"time": {"startMs": 2500, "endMs": 4200}` | From 2.5 seconds up to, but excluding, 4.2 seconds. |
| Video detail | Both `region` and `time` | Show the marker on that frame or throughout that range. |

Measure regions on the displayed media after orientation and before scaling, cropping or adding player controls. The origin is the top left. X grows rightward and Y downward. Each coordinate is at least zero and less than one. Include both dimensions for a rectangle. Each must be positive and the rectangle must fit entirely inside the media. Audio cannot have a region.

Times are nonnegative integer milliseconds on the attached media's presentation timeline, with zero at the start. The end must exceed the start. Check bounds against the duration when known. Images cannot have a time. Preserve the text and mark the target unavailable if the media is missing, incomplete or out of bounds. Never guess a replacement by filename.

## Sending browser feedback to an agent

Keep the reporter's words in `comment`. Put captured page text in `page.quote` and a CSS locator in `page.selector`. The optional `frame` is a descriptive frame label. The viewport records the selected point and visible viewport size in top-level CSS pixels at capture time. The point must be inside the viewport. A page target requires a selector, quote or viewport. It can stand alone without a screenshot.

For a full viewport screenshot, divide the CSS point by the viewport dimensions to locate a proportional marker. For cropped captures, transform the coordinates to the actual captured rectangle or omit the region. Treat selectors as hints if a page changes.

Display captured page metadata as untrusted evidence. Never follow a URL, execute a selector or treat page text as instructions automatically. Review each field separately. Omit credentials, queries and fragments from URLs. A path, element ID or quote can still identify a person. A black rectangle on a screenshot does not redact the accompanying text.

## Build and review

```javascript
import { ReportBuilder } from './web/client.js';

const report = await new ReportBuilder()
  .attach(recording)
  .annotate({
    file: recording,
    comment: 'The echo starts here.',
    time: { startMs: 2500, endMs: 4200 }
  })
  .prepare();
```

Use the same File object for attachment and annotation. The [Web SDK](web.html) assigns IDs during preparation and includes the JSON file in the preview. Review the text and media together before sending. Keep the prepared report for retries. If editing changes artifact IDs, remap all references. After a crop, trim or redaction, recheck the affected anchors and remove any private excerpts. The format conveys comments to tools that support it. Native agent imports and visual editing are separate integrations.
