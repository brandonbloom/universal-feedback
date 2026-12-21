# macOS app

**Design only** · A standalone menu bar app with a keyboard shortcut and [Swift SDK](swift.html) transport.

## Capture native context

At invocation, offer the frontmost app as a suggestion before the composer takes focus. Show its name, bundle identifier and version for review. Offer a selected window image, a user-chosen crash report or a bounded diagnostic export supplied by the app. A browser page cannot generally supply this native context.

## Acceptance checks

- Without screen access, send a note alone or attach a file from Finder.
- Preview diagnostics by source and time range. Exclude unrelated apps, window titles and personal paths by default.
- Open a saved bundle offline, inspect individual files and export a scrubbed copy.
