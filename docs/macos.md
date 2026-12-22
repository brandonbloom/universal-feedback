# macOS app

**Alpha · macOS 14 or later.** Send feedback from the menu bar while you’re using another app. You can also [capture a Safari tab](extension.html#browsers) or save your feedback offline.

<img class="screen" src="screens/mac-draft.png" alt="Mac feedback draft with a picture between two paragraphs, a generated subject and a suggested screenshot">

The app appears in the Dock and Command-Tab switcher while the composer or feedback library is open. Close both windows to return to menu bar mode. Switching back to the app never starts a capture.

## Siri and Shortcuts

Say “Start a report in Feedback” or add **Compose Feedback** in Shortcuts. Leave **Message** blank or pass the result of **Dictate Text**. The app saves the active draft before opening a new one. This shortcut skips automatic screenshot and app suggestions. Review the draft and choose **Send** to deliver.

## Compose feedback

1. Open the speech bubbles menu and choose **Compose Feedback…**. If the menu shows **⌥⇧⌘F**, you can also press Option-Shift-Command-F.
2. Write a message or add a file. Paste a screenshot with Command-V, drag files onto the message or choose **Add → Choose Files…**. One picture lands at the cursor, so you can keep writing below it. Several at once go to the gallery.
3. Choose **+ Subject** to add a subject. On supported Macs, Apple Intelligence can suggest one from the message on your device. Edit the suggestion, choose **×** to leave the subject out or send it as shown.
4. Under **Suggested**, choose **+** to add the app’s name and version or **×** to dismiss them. Anything you leave there stays out of the report. Window titles and source paths are never included.

Open the menu on a picture or video to choose **Move Up**, **Move Down** or **Move to Gallery**. In the gallery, choose **Insert in Message** to put it at the cursor. Removing a picture keeps the words around it.

The reporting app name and version identify Feedback itself. They travel with new reports even if you omit the app you were using. Retries keep the original values.

Check the draft before sending. You can see image thumbnails, expand text previews up to 4 KiB and remove attachments. Click an image to enlarge it or choose **Inspect…** beside any file. **Save As…** saves a copy of the attachment from the draft, even offline. If a file changes on disk, remove it and select it again to include those changes.

Choose **Annotate…** from a media item’s menu to comment on an image, video or audio file. Pick a point on an image or enter a time in seconds for a recording. Add an end time for a range. You can edit or remove comments before sending. Removing the file removes its comments.

The app sends filenames, file contents and embedded metadata unchanged. Choose up to 16 nonempty files totaling at most 128 MiB.

## Capture the screen

Choose **New Feedback with Screenshot…** in the menu bar to capture the display under the pointer before the composer opens. The app saves any existing draft separately and attaches the screenshot to a new editable draft. Nothing is sent. Choose **Cancel Capture** in the menu while capture is running to keep the original draft. If screen access is off, the app helps you [turn it on](#screen-access) first, then takes the screenshot.

With screen recording access, a new draft can suggest a screenshot of the display under the pointer. Click the preview to enlarge it. Resuming a saved draft never takes another screenshot.

- Choose **+** to attach the screenshot or **×** to dismiss it. **Add all** includes all suggestions.
- A suggested screenshot stays in memory. Sending without choosing leaves it out. Closing or switching drafts discards it.
- **Retry** captures the current display and attaches the image if a suggestion fails.

<h3 id="screen-access">Turn on screen access</h3>

Choose **Allow** beside **Screen Recording** in a draft. System Settings opens with a small panel at the bottom of its window. Drag **Feedback** from the panel into the list above and confirm with your password or Touch ID. The app restarts itself if macOS needs that for the change to apply. Your draft comes back with a screenshot suggestion, leaving System Settings out of the picture.

- If macOS asks to quit and reopen Feedback, either answer works.
- Choose the back arrow to return without changing anything, or **×** in the draft to skip screenshots for now.
- To avoid dragging, use the add button under the list and choose Feedback in Finder.
- macOS can ignore an old permission after an update, even though its switch looks on. **Allow** clears Feedback’s old entry first. Other apps keep theirs.

Choose **Capture → Screenshot** or **Capture → Record silent video**. Pick **Current Display**, **All Displays** for one file per display, or **Choose Windows, Apps or Display…** to use the system picker. Display captures need [screen access](#screen-access). The system picker doesn’t. Direct display captures exclude the feedback app. Check the preview for other apps and notifications.

On macOS 15 or later, **Stop** adds the recording to the draft. **Cancel** or closing the draft discards it. You can also stop or cancel from the menu bar. Recording stops after 30 seconds and includes no microphone or system audio. Use **Preview Recording** to check a clip. On macOS 14, use **Choose Files…** to add an existing video.

Each capture can add up to 64 MiB within the draft’s file limits. If a capture exceeds those limits, the app discards the entire capture. Try a shorter clip or a single window.

## Save or send

Edits and selected attachments save automatically on this Mac. Closing the window or quitting keeps the active draft. Open the composer again to resume it. **New Draft** saves the previous draft and starts a blank one.

Open the arrow beside **Send** or **Retry** for two ways to save.

- **Save Draft** (Command-S) saves immediately and closes the composer.
- **Save Bundle…** saves the [report](sink.html) as an unencrypted `.ufb` file, which any unzip tool opens, and leaves the draft open.

Neither option sends feedback. If saving fails, the composer keeps your edits in memory and pauses delivery until it can save a copy for retries.

Check **To** at the top of the draft. Click the info button to inspect the exact receiver address. Apart from [email](#email), the Mac app sends only to `127.0.0.1`. New drafts use the named destination supplied at launch, if configured. To send to another receiver on this Mac, type its address after **To**, such as `127.0.0.1:57704`. Pick the named destination from the suggestions to switch back. Saved drafts keep their own port across restarts, even if the preset changes.

**Codex on this Mac** means Codex can act on your message. Attachments provide context only. Other local receivers do not get that handoff from this app. Choose **Send** or press Command-Return.

**Send checks** warns you before sending if the message mentions a screenshot, recording or attachment that appears to be missing. If a suggested screenshot could be the missing one, choose **Add Screenshot** or **Send Without It**. For a custom or changed destination, check the exact address before sharing files, app details or text flagged as potentially private. These checks run locally. Binary files and large attachments may go unchecked. Choose **Cancel** to return to the draft, or confirm to send the files shown.

The window closes and the local draft is removed once delivery and any local handoff succeed. If either fails, **Retry** sends the same report to the same destination, so it counts once. Choose **Edit** to change the content. Changes create a new report and leave any accepted copy at the receiver.

<h2 id="email">Email your feedback to anyone</h2>

1. Click **To** and type any email address. The person who gets it doesn’t need UFB. Addresses from your recent feedback appear as you type. Pick one with the mouse, or with the arrow keys and Return or Tab. Press Escape to put back the last destination.
2. Choose **Open Email**. Your mail app opens a new message with your words, files and any app details you added. Check it and send it from there.

The composer closes once your mail app has the message, and the feedback moves to **Sent feedback**. That copy keeps your words and the filenames, not the files. The app can’t see whether you sent the email, so finish or save it in your mail app. If your mail app doesn’t open, the draft stays.

The email is an ordinary one, with no `.ufb` file. A picture in your message appears as its filename in brackets, such as `[Results.png]`, and the file is attached. Comments on pictures and recordings become sentences below the message. The person will see your email address, and replies come back to you.

The last line says “Sent with UFB” with a link, which is the same for everyone. Turn off **Mention UFB** to leave it out of this and later emails.

<img class="screen" src="screens/mac-email.png" alt="Mac draft addressed to an email address, with Open Email beside the message options">

Apple Mail receives the files directly. Other mail apps don’t accept files this way, so the composer first names the ones to attach. Choose **Continue** to open the message and show the files in Finder.

**Send checks** asks first if a file you mention seems to be missing, if the message may contain a credential, or if the email is over about 20 MB.

<h2 id="security">Report a security problem</h2>

Open the menu beside **Send** and choose **This Is a Security Problem**. Nothing is sent. The composer then says where your report goes.

- To find a site’s private contact, type the site in **To**, such as `example.org`, and press Return. The app looks for the site’s `security.txt` and `ufb.json`, and shows what it found.
- If the contact is an email address, it replaces the site in **To**. Check it, then choose **Open Email**.
- If the contact is a web page, choose **Copy Message**, open the page and paste. For a GitHub repository, that is the project’s security page.
- You can always type an address you trust.

These reports stay out of **Sent feedback**, so once **Open Email** opens your mail app, the email there is your only copy. A saved draft stays until you send or delete it. Read more about [security problems](security.html).

## Drafts and sent feedback

Choose **Open…** from the menu bar. Use **Search feedback** (Command-F) to filter drafts and sent reports by subject, message or filename. You can also search by short reference or full report ID. The search stays on this Mac and skips attachment contents. Press Escape in the field to clear the search.

Under **Drafts**, choose a draft to continue working on it. Switching saves your edits. **Current** marks the active draft. **Retry** marks a report awaiting delivery confirmation. The trash button deletes a draft and its local attachments after confirmation. This also removes its retry information.

**Resume Draft** (Command-N) returns to your active draft. **New Draft…** (Shift-Command-N) starts another. Drafts include the message, subject, selected app details, email address or receiver port and attachment contents. They live in a private folder at `~/Library/Application Support/com.fulbloom.ufb.mac/Drafts`, excluded from backup.

Under **Sent feedback**, select a report to read its subject, message, date and attachment names. Expand the eight-character **Reference** to reveal the full report ID for copying, even offline. The list holds up to ten recent sends. You can also jump directly to a report from the **Recent Feedback** submenu.

<img class="screen" src="screens/mac-sent.png" alt="Sent feedback showing the subject, message and attachment filename">

Selecting a report loads its status and any replies from the receiver on this Mac. Choose **Open Report in Browser** to see it there, where you can also answer. If the receiver is unavailable, the local summary remains readable. Choose **Retry** to check again. Reports sent by earlier versions show only the local summary.

The local history stores subjects, messages, report IDs, dates, email addresses, receiver addresses and filenames in `~/Library/Application Support/com.fulbloom.ufb.mac/recent.json`. It omits attachment contents.

Choose **Recent Feedback → Clear Local History…** to clear the list. Reports at the receiver and local automation records remain intact.
