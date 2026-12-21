# iOS app

**Design only** · The [Swift SDK](swift.html) provides transport. The app and share extension are planned.

## Capture from another app

Share a screenshot, video or file into UFB. Show a preview, optional note and destination. Limit access to the items shared. A host app can supply diagnostics through its own integration. Never assume the share extension can inspect the originating app.

## Acceptance checks

- Save an offline draft and return to the source app without waiting for an upload.
- Mask an area of a screenshot and verify the exported file contains only the flattened result.
- Interrupt a video upload, relaunch and resume under the original receipt. Show progress in Sent.
