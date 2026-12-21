# macOS app

**Alpha · macOS 14 or later.** Send feedback from the menu bar while you’re using another app. You can also [capture a Safari tab](safari.html) or save your feedback offline.

<img class="screen" src="screens/mac-draft.png" alt="Mac feedback draft with an editable generated title, an optional app label and a local receiver">

## Compose feedback

1. Open the speech bubbles menu and choose **Compose Feedback…**. If the menu shows **⌥⇧⌘F**, you can also press Option-Shift-Command-F.
2. Write a message or add a file. Paste a screenshot with Command-V, drag files onto the message field or choose **Choose Files…**.
3. Give the report a title if you like. On supported Macs, Apple Intelligence can suggest one from the message on your device. Edit the suggestion, clear it to leave the title out or send it as shown. An unchanged suggestion is marked as generated in the report.
4. To identify the app you were using, select **Include app details**. The app name, bundle identifier and version appear below the checkbox when available. Leave it unchecked to omit those details. Window titles and source paths stay out of the report.

Check the draft before sending. You can see image thumbnails, expand text previews up to 4 KiB and remove attachments. If a file changes on disk, remove it and select it again to include those changes.

The app sends filenames, file contents and embedded metadata unchanged. Choose up to 16 nonempty files totaling at most 128 MiB.

## Capture the screen

If this Mac has already granted screen recording access, opening a new composer can suggest a screenshot of the display under the pointer. **Add Screenshot** puts it in the draft. **Dismiss** discards it. The suggestion stays in memory for up to 90 seconds and disappears when you close the window. It stays out of saved bundles and sends unless you add it.

Choose **Capture → Screenshot** or **Capture → Record silent video**. Pick **Current Display**, **All Displays** for one file per display, or **Choose Windows, Apps or Display…** to use the system picker. macOS may ask for screen recording access when you request a display capture. Direct display captures exclude the feedback app. Check the preview for other apps and notifications.

On macOS 15 or later, **Stop** adds the recording to the draft. **Cancel** or closing the draft discards it. You can also stop or cancel from the menu bar. Recording stops after 30 seconds and includes no microphone or system audio. Use **Preview Recording** to check a clip. On macOS 14, use **Choose Files…** to add an existing video.

Each capture can add up to 64 MiB within the draft’s file limits. If a capture exceeds those limits, the app discards the entire capture. Try a shorter clip or a single window.

## Save or send

**Save Bundle…** writes an unencrypted [bundle](bundle.html) without contacting a receiver. Closing the window keeps your draft until the app quits. Save a bundle before quitting if you want a copy for [inspection or delivery](cli.html). **New…** discards the draft after confirmation.

To send, enter the port of a trusted test receiver running on this Mac at `127.0.0.1`. Choose **Send** or press Command-Return. If the composer says **Local dogfood**, sending also lets Codex act on your message. Attachments provide context only.

If the message mentions a screenshot, recording or attachment that appears to be missing, the app warns you locally before sending. Choose **Cancel** to return to the draft or **Send Anyway** to send it as written.

The window closes once delivery and any local handoff succeed. If either fails, **Retry** uses the same report and destination and resumes unfinished files. Choose **Edit** to change the content. Changes create a new report and leave any accepted copy at the receiver.

## Recent feedback

Choose **Open…** from the menu bar to browse up to ten recent sends on this Mac. Select a report to read its title, message, date and attachment names. You can also jump directly to a report from the **Recent Feedback** submenu. Choose **Compose Feedback…** or **Resume Draft** in the history window, or press Command-N, to return to the composer without losing your work.

<img class="screen" src="screens/mac-sent.png" alt="Sent feedback showing the title, message and attachment filename">

Selecting a report requests details and follow-up notes from its saved loopback port. For older entries without a saved port, **Load Report** checks the local receiver configured for Codex approval. Check the displayed address first. Changing the draft’s port does not redirect history. If the receiver is unavailable or the details don’t match, the local summary remains readable. Choose **Retry** to check again.

Choose **Inspect…** to download one completed attachment and verify its length and SHA-256 against the receiver’s declaration. Use **Full Size** to scroll through an image. Text previews show the first 64 KB of UTF-8 text. **Save As…** writes the complete verified file, including files without previews. **Done** closes the preview.

The local history stores titles, messages, report IDs, dates, receiver ports and filenames in `~/Library/Application Support/com.fulbloom.ufb.mac/recent.json`. It omits attachment contents. On first use with the local collector, the app can recover completed sends whose messages match this Mac’s delivery records.

Choose **Recent Feedback → Clear Local History…** to clear the list and prevent another import. Reports at the receiver and local automation records remain intact.
