# macOS app

**Alpha · macOS 14 or later.** Send feedback from the menu bar while you’re using another app. You can also [capture a Safari tab](extension.html#browsers) or save your feedback offline.

In **To**, enter `owner/repo` or paste a [GitHub repository link](destinations.html#github-issues). UFB recognizes the repository locally and can [send an issue](#github) there. Open **Settings** and choose **Providers** to see which addresses each one recognizes.

<img class="screen" src="screens/mac-draft.png" alt="Mac feedback draft with a picture between two paragraphs, a generated subject and a suggested screenshot">

<h2 id="quick">Quick Feedback</h2>

Click the menu bar icon, or press Option-Shift-Command-F from any app. The screen freezes and a small form opens over it.

<img class="screen" src="screens/mac-quick.png" alt="Quick Feedback over a frozen screen, with a message and two pictures">

1. Write what happened. The cursor is already in the message.
2. Click a window or drag over an area to add a picture. Do it as often as you like, before or after you write. The buttons add the front window or the whole screen. Click a thumbnail to look closer, or **×** to remove it.
3. Choose **Send** or press Command-Return. If a [check](#send) needs an answer first, it appears in the form.

The picture is of the moment you opened the form, so it can catch an open menu or a message that has since gone. A click on a window shows it as it looked, including anything in front of it. The frozen screen stays in memory until the form closes. Only the parts you pick go into the draft.

- **Record.** Hold Option, or choose the video button, then click a window or drag over an area. The form steps aside while it records the live screen without sound for up to 30 seconds. Click the red timer in the menu bar to stop. This needs macOS 15 or later.
- **Use the full form.** The arrows beside **Send** open the [full form](#compose) with everything in place, where you can add files, a subject or another destination. The arrows in its toolbar bring you back.
- **Come back later.** Press Escape, choose **×** or switch to another app. The form closes and keeps your draft.
- **Without [screen access](#screen-access)**, the form still opens for writing. Choose **Allow** to add pictures.

### In the menu bar

Clicking the icon opens the menu instead when something waits for you. Right-click always opens the menu.

| Icon | Meaning |
| --- | --- |
| Dot | The team replied to your feedback or asked a question. Choose a question to answer it in Quick Feedback. |
| Pencil | You have an unsent draft from the last day. Choose **Continue Your Draft**. |
| Red timer | A recording is running. Click it to stop. |
| Check mark | Your feedback arrived. It shows the receiver’s number for a few seconds. |

**New Feedback…** always starts fresh and keeps your other draft. Hold Option to record instead. The app looks for replies once a minute from receivers on this Mac, and every ten minutes from [your tracker](#tracker) and [GitHub](#github).

## The Dock

The app appears in the Dock and Command-Tab switcher while the composer or feedback library is open. Close both windows to return to menu bar mode. Switching back to the app never starts a capture.

## Siri and Shortcuts

Say “Start a report in Feedback” or add **Compose Feedback** in Shortcuts. Leave **Message** blank or pass the result of **Dictate Text**. The app saves the active draft before opening a new one. This shortcut skips automatic screenshot and app suggestions. Review the draft and choose **Send** to deliver.

<h2 id="compose">Use the full form</h2>

1. Open the full form with the arrows in [Quick Feedback](#quick), or choose **New Feedback** in the feedback window.
2. Write a message or add a file. Paste a screenshot with Command-V, drag files onto the message or choose the paperclip (Shift-Command-A). One picture lands at the cursor, so you can keep writing below it. Several at once go to the gallery.
3. Type a **Subject** if you like. On supported Macs, Apple Intelligence can suggest one from the message on your device. Edit the suggestion, choose **×** to leave the subject out or send it as shown.
4. The name and version of the app you were using appear in gray below the message. Choose **×** to leave them out this time, or [change the rule](#settings). The **+** menu at the bottom brings them back. Window titles and source paths are never included.

Open the menu on a picture or video to choose **Move Up**, **Move Down** or **Move to Gallery**. In the gallery, choose **Insert in Message** to put it at the cursor. Removing a picture keeps the words around it.

The reporting app name and version identify Feedback itself. They travel with new reports even if you omit the app you were using, and the menu beside **Send** shows them. Retries keep the original values.

Check the draft before sending. You can see image thumbnails, expand text previews up to 4 KiB and remove attachments. Click an image to enlarge it or choose **Inspect…** beside any file. **Save As…** saves a copy of the attachment from the draft, even offline. If a file changes on disk, remove it and select it again to include those changes.

Choose **Annotate…** from a media item’s menu to comment on an image, video or audio file. Click an image to point at something, or enter a time in seconds for a recording. Add an end time for a range. Numbers tie the comments to their points. Select a comment or its number to edit it. Removing the file removes its comments.

The app sends filenames, file contents and embedded metadata unchanged. Choose up to 16 nonempty files totaling at most 128 MiB.

## Capture the screen

[Quick Feedback](#quick) is the fastest way to add pictures and recordings. The full form has its own controls.

With screen recording access, a new draft can suggest a screenshot of the display under the pointer. Click the preview to enlarge it. Resuming a saved draft never takes another screenshot.

- Choose **+** to attach the screenshot or **×** to dismiss it.
- A suggested screenshot stays in memory. Sending without choosing leaves it out. Closing or switching drafts discards it.
- **Try Again** captures the current display and attaches the image if a suggestion fails.

<h3 id="screen-access">Turn on screen access</h3>

Choose **Allow** in Quick Feedback, or beside **Screen Recording** in the full form. System Settings opens with a small panel under the list of apps. Drag **Feedback** from the panel into the list above. The panel disappears, and you confirm with your password or Touch ID. The app restarts itself if macOS needs that for the change to apply. Your draft comes back, leaving System Settings out of the picture.

- If macOS asks to quit and reopen Feedback, either answer works.
- Choose the back arrow to return without changing anything, or **×** in the draft to skip screenshots for now.
- To avoid dragging, use the add button under the list and choose Feedback in Finder.
- macOS can ignore an old permission after an update, even though its switch looks on. **Allow** clears Feedback’s old entry first. Other apps keep theirs.

Open the camera menu and choose **Screenshot** or **Record silent video**. Pick **Current Display**, **All Displays** for one file per display, or **Choose Windows, Apps or Display…** to use the system picker. Display captures need [screen access](#screen-access). The system picker doesn’t. Direct display captures exclude the feedback app. Check the preview for other apps and notifications.

On macOS 15 or later, **Stop** adds the recording to the draft. **Cancel** or closing the draft discards it. You can also stop or cancel from the menu bar. Recording stops after 30 seconds and includes no microphone or system audio. Use **Preview Recording** to check a clip. On macOS 14, use the paperclip to add an existing video.

Each capture can add up to 64 MiB within the draft’s file limits. If a capture exceeds those limits, the app discards the entire capture. Try a shorter clip or a single window.

<h2 id="send">Save or send</h2>

Edits and selected attachments save automatically on this Mac. Closing the window or quitting keeps the active draft. Choose **Continue Your Draft** in the menu bar to resume it. After a day without a change, the draft waits in the feedback window instead. **New Draft** saves the previous draft and starts a blank one.

To save a copy as a file, open the menu beside **Send** or **Retry** and choose **Save a Copy…**. It saves the [report](sink.html) as an unencrypted `.ufb` file, which any unzip tool opens, and leaves the draft open.

If the app recognizes the destination but can’t send there, such as a website, the button itself becomes **Save**. Point at the red mark in **To** to see why.

Saving never sends feedback. If saving fails, the composer keeps your edits in memory and pauses delivery until it can save a copy for retries.

Check **To** at the top of the draft. Click the info button to inspect the exact receiver address. Apart from [email](#email) and [GitHub issues](#github), the Mac app sends only to `127.0.0.1` and to [your tracker](#tracker), if it has one. New drafts use the named destination supplied at launch, if configured. To send to another receiver on this Mac, type its address after **To**, such as `127.0.0.1:57704`. Pick the named destination from the suggestions to switch back. Saved drafts keep their own port across restarts, even if the preset changes.

**Codex on this Mac** means Codex can act on your message. Attachments provide context only. Other local receivers do not get that handoff from this app. Choose **Send** or press Command-Return.

If something needs your answer, **Send** asks everything in one panel: a screenshot you mention but didn’t attach, a likely password, a rule set to **Ask**, or a receiver this Mac doesn’t trust yet. Tick **Trust … from now on** to stop hearing about that receiver. **Back to Draft** sends nothing. The checks run on this Mac. They can miss things, and pictures and large files go unchecked.

<h2 id="tracker">Send to a private tracker</h2>

Whoever installs the app can name one private tracker with `-UFBTracker`, and new drafts then go there. See [how to install it that way](contribute-apple.html#send-to-a-tracker). You don’t sign in. The app proves to the tracker with Apple’s App Attest that it is a genuine copy, which takes macOS 27 and a build that the tracker accepts.

The tracker recognizes this Mac, so **From** shows it and **Anonymous** isn’t offered. To have the reports count as yours, click **From** and choose **Link to My Account**. Your browser opens a page where you sign in once and confirm. Reports you already sent from this Mac move to your account too.

If the tracker or Apple refuses the app, nothing is sent and your draft stays open.

<h2 id="secrets">Passwords, keys and photo locations</h2>

Text that looks like a password or key gets a red underline when you pause. Point at it or click it, then choose **Remove** or **Keep**. A black bar marks removed text, and whoever gets the report sees `[removed]`. Click the bar and choose **Put Back** to undo it. The app forgets the original text when it quits.

Photos leave without the location where they were taken. A small mark on the picture says so. Click it and choose **Put Back** to include the location. The file on your Mac never changes. Videos keep theirs.

<h2 id="settings">Settings</h2>

- **Signature** holds the lines at the end of an email.
- **Destinations** lists everywhere you’ve sent feedback. **To** suggests from it. Open one to change its rules or whether you trust it. Remove it and the app forgets it.
- **App Details** and **Photo Locations** each have a rule: **Always**, **Ask** or **Never**. One destination can differ from everywhere else.
- **Providers** shows the kinds of address that **To** recognizes.

These choices stay on this Mac. [Security reports](#security) never add a destination.

The window closes and the local draft is removed once delivery and any local handoff succeed. If either fails, **Retry** sends the same report to the same destination, so it counts once. Choose **Edit as New Draft** to change the content. Changes create a new report and leave any accepted copy at the receiver.

<h2 id="email">Email your feedback to anyone</h2>

1. Click **To** and type any email address. The person who gets it doesn’t need UFB. Your [destinations](#settings) appear as you type, with the rest of the best match in gray. Press Tab or Return to take it, or pick another with the mouse or the arrow keys. Escape puts the last destination back.
2. Choose **Open Email**. Your mail app opens a new message with your words, files and any app details you added. Check it and send it from there.

The composer then closes and lists the report under **Sent**. It can’t see whether you sent the email, so it assumes you did. If your mail app doesn’t open, the draft stays.

The email is an ordinary one, with no `.ufb` file. A picture in your message appears as its filename in brackets, such as `[Results.png]`, and the file is attached. Comments on pictures and recordings become sentences below the message. The person will see your email address, and replies come back to you.

Your signature comes last. The original one says “Sent with UFB” with a link, which is the same for everyone. To leave it out of one email, point at it and click **×**. To bring it back, open the **+** menu beside the camera and choose **Signature**. Choose **Signature Settings…** there to write your own, or to stop adding one to new emails.

<img class="screen" src="screens/mac-email.png" alt="Mac draft addressed to an email address, with Open Email">

Apple Mail receives the files directly. Other mail apps don’t accept files this way. The composer first names the files to attach, then opens the message and shows them in Finder.

**Open Email** asks first if a file you mention seems to be missing, if your feedback may contain a password, or if the email is over about 20 MB.

<h2 id="github">Send to GitHub Issues</h2>

If you use GitHub’s [`gh` tool](https://cli.github.com), the Mac app can open issues with the account you signed in to there.

1. In Terminal, run `gh auth login` once. **Settings > Providers** then shows your account.
2. In UFB, click **To** and type a repository, such as `example/board`, or paste a link to one. **From** shows your account.
3. Choose **Send**. If anyone can read the repository’s issues, UFB asks first.

The issue appears under **Sent** with its status and comments, and you can answer there. If UFB can’t tell whether an issue arrived, **Retry** finds the first one instead of opening another. To make that work, UFB ends each text with a comment that GitHub doesn’t show.

UFB asks `gh` for its token each time and never saves it. To stop, run `gh auth logout`.

### Finish in the browser

Without an account, the button is **Open Issue**. GitHub opens with your subject, message and app details filled in, and you submit the issue there. UFB can’t see whether you did, so it lists the report under **Sent** without comments. If you’re signed in and GitHub can’t find the repository, UFB says so and keeps your draft open. To do this while signed in, open the menu beside **Send** and choose **Open Issue in Browser**.

GitHub takes files from other apps only if you can push to the repository, and only pictures and videos. For anything else, UFB opens the browser too. It names the files first and shows them in Finder, so you can drag them into the issue. If your message is too long for a link, UFB copies it for you to paste.

A [security problem](#security) never becomes an issue.

<h2 id="from">Say who it’s from</h2>

To add your name, open the **+** menu beside the camera and choose **From**. Then click the **From** line. Type any name, or choose **Anonymous** to ask the receiver not to find out who you are. Nobody checks a typed name. The person who gets an email always sees your address, so **Anonymous** isn’t offered there.

<h2 id="security">Report a security problem</h2>

Open the menu beside **Send** and choose **This Is a Security Problem**. Nothing is sent. The composer then says where your report goes.

- To find a site’s private contact, type the site in **To**, such as `example.org`, and press Return. The app looks for the site’s `security.txt` and `ufb.json`, and shows what it found.
- If the contact is an email address, it replaces the site in **To**. Check it, then choose **Open Email**.
- If the contact is a web page, choose **Copy Message**, open the page and paste. For a GitHub repository, that is the project’s security page.
- You can always type an address you trust.

These reports stay out of **Sent**. A saved draft stays until you send or delete it. Read more about [security problems](security.html).

<h2 id="history">Drafts and sent feedback</h2>

Choose **Show All Feedback** from the menu bar. Use **Search feedback** (Command-F) to filter drafts and sent reports by subject, message or filename. You can also search by short reference or full report ID. The search stays on this Mac and skips attachment contents. Press Escape in the field to clear the search.

Under **Drafts**, choose a draft to continue working on it. Switching saves your edits. **Current** marks the active draft. **Unconfirmed** marks a report that the receiver hasn’t confirmed. Point at a draft and choose the trash button, or right-click it, to delete the draft and its local attachments after confirmation. This also removes its retry information.

Pick a draft in the list to write in it right there. **New Feedback** (Command-N) starts another. To move the draft you’re writing to a window of its own, click the windows button in the toolbar. A draft is open in one place at a time, and **Edit Here** brings it back. Drafts include the message, subject, selected app details, email address or receiver port and attachment contents. They live in a private folder at `~/Library/Application Support/com.fulbloom.ufb.mac/Drafts`, excluded from backup.

Under **Sent**, select a report to read its subject, message and date, with its pictures and files in place. Click a picture, recording or file to open it or save a copy. Reports sent by earlier versions list only the filenames. Expand the eight-character **Reference** to reveal the full report ID for copying, even offline. The list holds up to ten recent sends. You can also jump directly to a report from the **Recent Feedback** submenu.

<img class="screen" src="screens/mac-sent.png" alt="Sent feedback showing the subject, message and picture">

Selecting a report loads its status and any replies from where you sent it. Choose **Open Report in Browser** to see it there. A report that waits for your answer moves to **Needs Your Reply** at the top of the list. If the receiver is unavailable, the local summary remains readable. Choose **Try Again** to check again. Reports sent by earlier versions show only the local summary.

To add something to a report you already sent, write under the last message. Add files and captures with the same buttons as in a draft, or drop or paste them anywhere on the report. It joins the conversation as a new message, and the original stays as you sent it. An unfinished reply is saved with its report. Receivers that don’t give reports an address, and emails, have no reply box.

If you left out a suggested screenshot or the app’s details when you sent the report, the reply’s **+** menu still has them. They stay in a private folder at `~/Library/Application Support/com.fulbloom.ufb.mac/Unsent` for 30 days, or until the report leaves the list. Choose **Clear Unsent** in that menu to delete them now. Nothing is kept for a [security problem](#security).

The local history stores subjects, messages, report IDs, dates, email addresses, receiver addresses and filenames in `~/Library/Application Support/com.fulbloom.ufb.mac/recent.json`. Copies of the files you sent, and the comments on them, are in the private `Sent` folder beside it, excluded from backup. They go away when the report leaves the list or you clear it. Nothing is kept for a [security problem](#security).

Choose **Clear…** beside **Sent** to clear the list. Reports at the receiver and local automation records remain intact.
