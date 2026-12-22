# Content types

A screenshot can be the whole report. A log can support a two-line message. Both are attachments, even when the editor places one of them directly beside the message.

## What goes in a draft

| Content | How it appears | Where it travels |
| --- | --- | --- |
| Subject and message | Optional subject above the main writing area | Report fields. In a standalone Markdown report, the message is the body. |
| Image | Inline preview or gallery thumbnail | Original image or the masked copy chosen by the sender |
| Video | Gallery item with playback where supported | Video file |
| Audio | File with an optional timed comment | Audio file |
| Text, logs and other files | Filename, size and an optional text excerpt | The entire selected file, including bytes beyond the preview |
| Details | Related values grouped by source, such as app name and version | Common report fields or a named [collector profile](profiles.html) |
| Annotation | A comment on a point, passage, moment or range | A separate [annotations file](annotations.html) linked to the target |

A **suggestion** gives the sender a choice. The browser extension preselects the tab capture and asks for confirmation before sharing it. Selected text stays out until added. An app can mark a suggestion as [important](web.html#suggestions) to ask about it once at **Send**. Check what a screenshot reveals before adding it. A comment pin does nothing to conceal the pixels underneath.

## What each editor can do

| Editor | Add and inspect | Mark up |
| --- | --- | --- |
| [Embedded web composer](web.html) | Drop files, preview images, video and text, capture a screen or short recording where available | Image points and video times or ranges. Sites can also enable page comments and design suggestions. |
| [Bundle Studio](web-app.html) | Paste images, drop files, capture media and inspect bundles | Add image points and video times or ranges to a draft. Open an imported report for inspection. |
| [Chromium](extension.html) and [Safari](safari.html) | Suggest the visible tab and selected text where available. Preview images, video and text. | Cover sensitive areas on the captured screenshot. The popup has no timed comment editor. |
| [Mac](macos.html) | Capture a screen or window, drop files, inspect images and text | Choose an image point or type a time or range for audio or video. |
| [iPhone and iPad](ios.html) | Choose photos and files, paste images and preview text | Use the media menu for image points and typed audio or video times and ranges. |

Playback depends on device and codec support. If a preview fails, keep the file available by name and size so the sender can remove it. Readers should preserve unfamiliar attachments without executing them.

## Adding comments with an SDK

For a freeze from 2.5 to 4.2 seconds, attach the video first. Use its artifact ID or file handle, even if two clips share a filename. The end is exclusive.

| SDK | How to add comments |
| --- | --- |
| [JavaScript](web.html) | Call `ReportBuilder.annotate` with the selected file, comment and target. Also supports rectangles and page targets. |
| [Swift](swift.html) | Build `MediaComment` values. Add the artifact and bytes returned by `try MediaComment.attachment(comments, for: artifacts)`. |
| [Android](android.html) | Pass a list of `MediaComment` values to `draft.review(comments)`. |
| [Go](go.html) | Call `draft.Annotate(comments)` with a slice of `ufb.MediaComment` values. |
| [Python](python.html) | Use the new manifest and files returned by `ufb.annotations.annotate(manifest, files, comments)`. |

The Swift, Kotlin, Go and Python helpers take millisecond offsets and optional point coordinates. They write the same timestamp strings as this JavaScript example.

```js
builder.annotate({
  file: clip,
  comment: "The picture freezes here.",
  time: { start: "2500ms", end: "4200ms" }
})
```

Use a [bundle](bundle.html) or [resumable delivery](delivery.html#resumable) to preserve the relationship. A simple form can send files but loses the profile and target identifiers. Prepare the report once and reuse it for retries.
