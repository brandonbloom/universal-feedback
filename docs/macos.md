# macOS app

**Alpha · macOS 14 or later.** Send feedback from the menu bar while you’re using another app. You can also [capture a Safari tab](extension.html#browsers) or save your feedback offline.

<img class="screen" src="screens/mac-draft.png" alt="Mac feedback draft with a picture between two paragraphs, a generated subject and a suggested screenshot">

The app appears in the Dock and Command-Tab switcher while the composer or feedback library is open. Close both windows to return to menu bar mode. Switching back to the app never starts a capture.

## Siri and Shortcuts

Say “Start a report in Feedback” or add **Compose Feedback** in Shortcuts. Leave **Message** blank or pass the result of **Dictate Text**. The app saves the active draft before opening a new one. This shortcut skips automatic screenshot and app suggestions. Review the draft and choose **Send** to deliver.

## Compose feedback

1. Open the speech bubbles menu and choose **Compose Feedback…**. If the menu shows **⌥⇧⌘F**, you can also press Option-Shift-Command-F.
2. Write a message or add a file. Paste a screenshot with Command-V, drag files onto the message or choose **Add → Choose Files…**. One picture lands at the cursor, so you can keep writing below it. Several at once go to the gallery.
3. Choose **+ Subject** to add a subject. On supported Macs, Apple Intelligence can suggest one from the message on your device. Edit the suggestion, choose **×** to leave the subject out or send it as shown. An unchanged suggestion is marked as generated in the report.
4. Under **Suggested**, choose **+** to add the app name, identifier and version or **×** to dismiss them. Anything you leave there stays out of the report. Window titles and source paths are never included.

Open the menu on a picture or video to choose **Move Up**, **Move Down** or **Move to Gallery**. In the gallery, choose **Insert in Message** to put it at the cursor. Removing a picture keeps the words around it.

The reporting app name and version identify Feedback itself. They travel with new reports even if you omit the app you were using. Retries keep the original values.

Check the draft before sending. You can see image thumbnails, expand text previews up to 4 KiB and remove attachments. Click an image to enlarge it or choose **Inspect…** beside any file. **Save As…** saves a copy of the attachment from the draft, even offline. If a file changes on disk, remove it and select it again to include those changes.

Choose **Annotate…** from a media item’s menu to comment on an image, video or audio file. Pick a point on an image or enter a time in seconds for a recording. Add an end time for a range. You can edit or remove comments before sending. Removing the file removes its comments.

The app sends filenames, file contents and embedded metadata unchanged. Choose up to 16 nonempty files totaling at most 128 MiB.

## Capture the screen

Choose **New Feedback with Screenshot…** in the menu bar to capture the display under the pointer before the composer opens. The app saves any existing draft separately and attaches the screenshot to a new editable draft. Nothing is sent. Choose **Cancel Capture** in the menu while capture is running to keep the original draft. If access is denied, the app keeps the original draft and shows how to enable screen recording.

With screen recording access, a new draft can suggest a screenshot of the display under the pointer. Click the preview to enlarge it. Resuming a saved draft never takes another screenshot.

- Choose **+** to attach the screenshot or **×** to dismiss it. **Add all** includes all suggestions.
- A suggested screenshot stays in memory. Sending without choosing leaves it out. Closing or switching drafts discards it.
- If screen access is unavailable, choose **Allow Screen Access…** to ask macOS for permission. **Retry** captures the current display and attaches the image. Check **System Settings → Privacy & Security → Screen & System Audio Recording** if needed. After an update, you may need to grant permission again. Use **Capture** to add a screenshot to the open draft.

Choose **Capture → Screenshot** or **Capture → Record silent video**. Pick **Current Display**, **All Displays** for one file per display, or **Choose Windows, Apps or Display…** to use the system picker. macOS may ask for screen recording access when you request a display capture. Direct display captures exclude the feedback app. Check the preview for other apps and notifications.

On macOS 15 or later, **Stop** adds the recording to the draft. **Cancel** or closing the draft discards it. You can also stop or cancel from the menu bar. Recording stops after 30 seconds and includes no microphone or system audio. Use **Preview Recording** to check a clip. On macOS 14, use **Choose Files…** to add an existing video.

Each capture can add up to 64 MiB within the draft’s file limits. If a capture exceeds those limits, the app discards the entire capture. Try a shorter clip or a single window.

## Save or send

Edits and selected attachments save automatically on this Mac. Closing the window or quitting keeps the active draft. Open the composer again to resume it. **New Draft** saves the previous draft and starts a blank one.

Open the arrow beside **Send** or **Retry** for two ways to save.

- **Save Draft** (Command-S) saves immediately and closes the composer.
- **Save Bundle…** exports an unencrypted [bundle](bundle.html) for [inspection or delivery](cli.html) and leaves the draft open.

Neither option sends feedback. If saving fails, the composer keeps your edits in memory and pauses delivery until it can save a copy for retries.

Check **To** at the top of the draft. Click the info button to inspect the exact receiver address. Apart from [email](#email), the Mac app sends only to `127.0.0.1`. New drafts use the named destination supplied at launch, if configured. To send elsewhere on this Mac, select **Custom local receiver…**, enter a port and choose **Use Receiver**. The address stays visible for custom destinations. Select the named destination again to switch back. Saved drafts keep their own port across restarts, even if the preset changes.

**Codex on this Mac** means Codex can act on your message. Attachments provide context only. Other local receivers do not get that handoff from this app. Choose **Send** or press Command-Return.

**Send checks** warns you before sending if the message mentions a screenshot, recording or attachment that appears to be missing. If a suggested screenshot could be the missing one, choose **Add Screenshot** or **Send Without It**. For a custom or changed destination, check the exact address before sharing files, app details or text flagged as potentially private. These checks run locally. Binary files and large attachments may go unchecked. Choose **Cancel** to return to the draft, or confirm to send the files shown.

The window closes and the local draft is removed once delivery and any local handoff succeed. If either fails, **Retry** uses the same report and destination and resumes unfinished files. Choose **Edit** to change the content. Changes create a new report and leave any accepted copy at the receiver.

<h2 id="email">Email your feedback to anyone</h2>

1. In the **To** menu, choose **Email Address…** and type any address. The person who gets it doesn’t need UFB.
2. Choose **Open Email**. Your mail app opens a new message with your words, files and any app details you added. Check it and send it from there.
3. Back in the composer, choose **I Sent It** to move the draft to **Sent feedback**. Until then the draft stays, because the app can’t see whether your mail app sent it.

The email is an ordinary one, with no `.ufb` file. A picture in your message appears as its filename in brackets, such as `[Results.png]`, and the file is attached. Comments on pictures and recordings become sentences below the message. The person will see your email address, and replies come back to you.

The last line says “Sent with UFB” with a link, which is the same for everyone. Turn off **Mention UFB** to leave it out of this and later emails.

<img class="screen" src="screens/mac-email.png" alt="Mac draft addressed to an email address, with I Sent It after the mail app opens">

Apple Mail receives the files directly. Other mail apps don’t accept files this way, so the composer opens the message, shows the files in Finder and names the ones to attach.

**Send checks** asks first if a file you mention seems to be missing, if the message may contain a credential, or if the email is over about 20 MB.

## Drafts and sent feedback

Choose **Open…** from the menu bar. Use **Search feedback** (Command-F) to filter drafts and sent reports by subject, message or filename. You can also search by short reference or full report ID. The search stays on this Mac and skips attachment contents. Press Escape in the field to clear the search.

Under **Drafts**, choose a draft to continue working on it. Switching saves your edits. **Current** marks the active draft. **Retry** marks a report awaiting delivery confirmation. The trash button deletes a draft and its local attachments after confirmation. This also removes its retry information.

**Resume Draft** (Command-N) returns to your active draft. **New Draft…** (Shift-Command-N) starts another. Drafts include the message, subject, selected app details, email address or receiver port and attachment contents. They live in a private folder at `~/Library/Application Support/com.fulbloom.ufb.mac/Drafts`, excluded from backup.

Under **Sent feedback**, select a report to read its subject, message, date and attachment names. Expand the eight-character **Reference** to reveal the full report ID for copying, even offline. The list holds up to ten recent sends. You can also jump directly to a report from the **Recent Feedback** submenu.

<img class="screen" src="screens/mac-sent.png" alt="Sent feedback showing the subject, message and attachment filename">

Selecting a report automatically loads details and follow-up notes from its saved local receiver. Older entries without a saved port use the local receiver configured for dogfooding, if available. Changing the draft’s port does not redirect history. If the receiver is unavailable or the details don’t match, the local summary remains readable. Choose **Retry** to check again.

Completed images download automatically for thumbnail previews. Click a thumbnail to enlarge it or choose **Inspect…** beside any completed file. The app verifies each download’s length and SHA-256 against the receiver’s declaration. **Full Size** lets you scroll through an image. Text previews show the first 64 KB of UTF-8 text. **Save As…** writes the complete verified file, including files without previews. **Done** closes the preview.

The local history stores subjects, messages, report IDs, dates, email addresses, receiver ports and filenames in `~/Library/Application Support/com.fulbloom.ufb.mac/recent.json`. It omits attachment contents. On first use with the local collector, the app can recover completed sends whose messages match this Mac’s delivery records.

Choose **Recent Feedback → Clear Local History…** to clear the list and prevent another import. Reports at the receiver and local automation records remain intact.
