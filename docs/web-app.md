# Web app

**Alpha** · [Open Bundle studio](app/) on localhost or HTTPS. Use synthetic data with the single-user demo receiver. Anyone with access to that receiver can read its shared inbox.

<img class="screen" src="screens/studio.png" alt="Bundle Studio with a sample draft and attachment controls">

## Make a local bundle

Write a sentence, attach files, or do both. App details are optional. **Capture screen** asks for permission, takes one frame and stops sharing. If the browser declines, choose **Add files** to attach an existing screenshot. Review filenames, text, image previews and app details. Remove unwanted evidence before continuing.

**Download .ufb** creates a portable [bundle](bundle.html) without contacting a receiver. Once the page has loaded, composition, inspection and download work disconnected. Reloading the page requires the site. Downloads remain on disk even after clearing the draft.

## Inspect a file

Drop one .ufb onto the page or choose **Open .ufb**. The app checks a stored ZIP32 archive with a `feedback.yaml` manifest, checks member names and sizes, and verifies SHA-256 for every attachment. It accepts the reference writers' contiguous entries in directory order. ZIP comments on the archive, compressed entries, ZIP64 and legacy JSON manifests are unsupported. The app displays the decoded manifest. A matching digest says nothing about authorship or safety.

Text previews show up to 8 KiB. PNG, JPEG, WebP and GIF previews use local blob URLs. Other formats show metadata only. Delivery includes the full files. There is no automatic redaction.

Imported bundles open read-only. Reports with [annotations](annotations.html) stay read-only to preserve references. For other reports, **Edit as new draft** lets you remove evidence and revise details. The next export or delivery review generates fresh IDs. Keep the original file to preserve its exact bytes.

## Recover private work

A temporary session forgets drafts and receipts on reload. On a trusted device, select **Remember draft & receipts** and wait for **Saved in this browser**. Choose **Restore** after reloading. Uncheck the option or choose **Forget saved data** to remove the stored copy. Neither action deletes submissions from the receiver.

IndexedDB holds one draft with files and a list of receipt IDs and dates for this origin. Anyone using the browser profile or running scripts on this origin can access them. There is no app-level encryption or account isolation. Use one tab at a time. Storage quotas, browser cleanup or concurrent edits can lose work. Download important drafts separately.

## Deliver and follow up

Enter a domain and choose **Find destination** to check its [site description](discovery.html). This contacts the site without sending the draft. Check the displayed address, method and supported content. The app selects the first supported public method. Choose a different method from the list if the site offers more than one. Protected destinations require sign-in, which this build does not implement. **Use local demo** returns to this site's receiver.

**Review & send** shows the destination and payload locally. Only **Send feedback** starts delivery. A simple form sends ordinary attachments and text together. Collector metadata requires resumable delivery. For resumable delivery, the app sends a declaration followed by the evidence. Acceptance can precede file uploads. If interrupted, retry without edits to reuse the same ID and resume from acknowledged offsets. Editing creates a separate submission and leaves any accepted data at the receiver.

The chosen destination lasts until reload. Only local demo receipts appear in **My receipts**. Open an entry there to fetch that submission and its notes. **Send note** posts a follow-up to the same receiver. Unsent follow-ups are temporary. The app never lists the shared inbox. Receipt IDs provide no access control.

For integrated pages see the [Web SDK](web.html). For sites without an integration see the [browser extension](extension.html).
