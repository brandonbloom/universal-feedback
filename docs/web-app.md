# Web app

**Alpha** · [Open Bundle studio](app/) on localhost or HTTPS. Use synthetic data with the single-user demo receiver. Anyone with access to that receiver can read its shared inbox.

## Make a local bundle

Write a sentence, attach files, or do both. App details are optional. **Capture screen** asks for permission, takes one frame and stops sharing. If the browser declines, choose **Add files** to attach an existing screenshot. Review filenames, text, image previews and app details. Remove unwanted evidence before continuing.

**Download .ufb** creates a portable [bundle](bundle.html) without contacting a receiver. Once the page has loaded, composition, inspection and download work disconnected. Reloading the page requires the site. Downloads remain on disk even after clearing the draft.

## Inspect a file

Drop one .ufb onto the page or choose **Open .ufb**. The app checks a stored ZIP32 archive with a `feedback.yaml` manifest, checks member names and sizes, and verifies SHA-256 for every attachment. It accepts the reference writers' contiguous entries in directory order. ZIP comments on the archive, compressed entries, ZIP64 and legacy JSON manifests are unsupported. The app displays the decoded manifest. A matching digest says nothing about authorship or safety.

Text previews show up to 8 KiB. PNG, JPEG, WebP and GIF previews use local blob URLs. Other formats show metadata only. Delivery includes the full files. There is no automatic redaction.

Imported bundles open read-only. **Edit as new draft** lets you remove evidence and revise details. The next export or delivery review generates fresh IDs. Keep the original file to preserve its exact bytes.

## Recover private work

A temporary session forgets drafts and receipts on reload. On a trusted device, select **Remember draft & receipts** and wait for **Saved in this browser**. Choose **Restore** after reloading. Uncheck the option or choose **Forget saved data** to remove the stored copy. Neither action deletes submissions from the receiver.

IndexedDB holds one draft with files and a list of receipt IDs and dates for this origin. Anyone using the browser profile or running scripts on this origin can access them. There is no app-level encryption or account isolation. Use one tab at a time. Storage quotas, browser cleanup or concurrent edits can lose work. Download important drafts separately.

## Deliver and follow up

**Review & send** shows the destination and payload locally. Only **Send bundle** starts delivery to the site's own `/ufb` endpoint. Acceptance can precede file uploads. If interrupted, retry without edits to reuse the same ID and resume from acknowledged offsets. Editing creates a separate submission and leaves any accepted data at the receiver.

Open an entry under **My receipts** to fetch that submission and its notes. **Send note** posts a follow-up to the same receiver. Unsent follow-ups are temporary. The app never lists the shared inbox. Receipt IDs provide no access control.

For integrated pages see the [Web SDK](web.html). For sites without an integration see the [browser extension](extension.html).
