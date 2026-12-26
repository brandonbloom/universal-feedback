# iOS app

**Alpha · iOS 17 or later.** Write feedback, attach a photo or file and save a draft on your device. You can also [capture a Safari tab](extension.html#browsers).

In **To**, enter `owner/repo` or paste a [GitHub repository link](destinations.html#github-issues). UFB recognizes the repository locally and can [open an issue](#github) there.

## Start a draft

1. Tap the pencil. Write a message, then tap the photo or paperclip button to add pictures or files. When you’ve copied an image, a **Paste** button appears too. One picture lands at the cursor, so you can keep writing below it. Several at once go to the gallery.
2. **Subject** is optional. On supported devices, Apple Intelligence can suggest one from your message on the device, marked with sparkles. Edit it, tap **×** to leave the subject out or send it as shown.
3. Check the attachments in the draft. You can preview images, expand text previews up to 4 KiB and choose **Remove** from a file’s menu to exclude it.
4. Tap **To** and type an email address or website, or pick a suggestion. The icon at the end of **To** says [who can read what you send](#settings). Tap it for the site’s name, address and privacy policy.

Open the menu on a picture or video to choose **Move Up**, **Move Down** or **Move to Gallery**. In the gallery, choose **Insert in Message** to put it at the cursor. Removing a picture keeps the words around it.

Choose **Annotate…** from a media item’s menu to comment on an image, video or audio file. Pick a point on an image or enter a time in seconds for a recording. Add an end time for a range. You can edit or remove comments before sending. Removing the file removes its comments.

Check filenames and contents. Photos leave without the place they were taken, and a black bar on the picture says so. Tap the bar and choose **Put Back** to keep the location this once. Everything else in your files stays as it is. The app collects no diagnostics.

A likely password or key gets a red underline after you stop typing. Tap it, then choose **Remove** or **Keep**. Removed text becomes a black bar, and the reader sees `[removed]`. Tap the bar to put the text back while the draft is open.

Choose up to 16 nonempty files totaling at most 16 MiB.

<img class="screen" src="screens/ios-draft.png" alt="iPhone draft with a picture between two paragraphs, a custom destination and Send in the toolbar">

<h2 id="email">Email your feedback to anyone</h2>

1. Tap **To** and type any email address. The person who gets it doesn’t need UFB. Addresses you sent to appear as suggestions. To forget one, remove it from [**Destinations**](#settings).
2. Tap **Next**. Mail opens a message with your words and files. Check it and tap Mail’s send button.

The email is an ordinary one, with no `.ufb` file. A picture in your message appears as its filename in brackets, such as `[Results.png]`, and the file is attached. Comments on pictures and recordings become sentences below the message. The person will see your email address, and replies come back to you.

The email ends with a signature. At first it says “Sent with UFB” with a link, which is the same for everyone. Tap **×** beside it to leave it out of this email. To change it or turn it off for later emails, tap **+** below the message and choose **Signature Settings…**.

<img class="screen" src="screens/ios-email.png" alt="iPhone draft addressed to an email address, with Next in the toolbar">

If you don’t have an account in Apple’s Mail app, UFB opens your default mail app instead. The report then counts as sent. With files, UFB copies the address and shows the share sheet instead. Pick your mail app there and paste the address. The app can’t see which app took the files, so it asks. Choose **I Sent It** or **Keep Draft**.

**Next** asks first if a file you mention seems to be missing, if a password is still in the message, or if the email is over about 20 MB.

<h2 id="from">Say who it’s from</h2>

Most feedback needs no name, so the draft doesn’t ask for one. To add one, tap **+** below the message, choose **From**, then tap the **From** line. Type any name, or choose **Anonymous** to ask the receiver not to find out who you are. Nobody checks a typed name.

**From** also appears by itself when it matters: when the destination learns your account or this device, or when a website asks who is writing. **Anonymous** isn’t offered where the receiver would know anyway.

If a website asks, tap **Sign In…**. The app says which login page it will open, and opens it in the system’s browser window, so your passkeys and saved passwords work. Signing in sends nothing from your draft and can’t change where it goes. If the site only asks, you can send without an account. If it needs one, **Send** offers the same sign-in.

A line with a checked person shows the account that the site will see. To leave it off one report, choose **No Name**. To sign out everywhere, tap the gear in the feedback list and choose **Accounts**. Each website has its own sign-in, and never hears about the others. Tokens stay in this device’s Keychain.

An interrupted report keeps the account it started with. If the site refuses an account, the report stays on your device.

<h2 id="security">Report a security problem</h2>

Tap the ellipsis beside **Send** and choose **This Is a Security Problem**. The page that **Send** opens before a public report offers this too. Nothing is sent. If **To** holds a website, the app looks for the site’s private contact in its `security.txt` and `ufb.json`, and shows what it found.

- **An email address:** tap **Next** to write the email.
- **A web page:** tap **Copy Message**, open the page and paste. For a GitHub repository, such as `github.com/example/board`, that is the project’s security page.
- **Nothing private:** type an email address you trust in **To**, or save a copy.

The app deletes its copy of these reports once they are sent. Read more about [security problems](security.html).

## Share from another app

1. Take a screenshot, or open a photo, video, file or web page. Tap **Share** and choose **UFB**. If it isn’t shown, tap **More**.
2. Say what happened. Remove any files you don’t want to include.
3. Tap **Save Draft**. It stays on your device, and you return to the app you were using.

Open UFB when you’re ready. Your draft opens with the message and files in place. Check the destination and tap **Send**. Nothing leaves your device before then. If you were already editing a report, the shared draft waits in **Feedback**.

UFB receives only the items you share. A shared link or text selection goes into the message. The same limits apply: 16 files totaling at most 16 MiB.

## Siri and Shortcuts

Say “Start a report in UFB” or add **Compose Feedback** in Shortcuts. Leave **Message** blank for a fresh draft or pass the result of **Dictate Text**. UFB saves supplied text on the device and opens it for editing. Close an open report before starting another. Check your destination and tap **Send** to deliver.

## Save or send

Your draft saves itself on this device as you write, with its files. Tap **×** or swipe down to close it, and find it in **Feedback** under **Drafts**. An empty draft isn’t kept. An address you haven’t finished typing isn’t saved either, so check **To** when you come back.

To delete a draft, tap the ellipsis beside **Send** and choose **Delete Draft**, or swipe it in the list.

**Save a Copy…** exports the [report](sink.html) to Files as an unencrypted `.ufb` file, which any unzip tool opens. Saving works offline.

For the private household test, tap **To**, choose **Fulbloom household**, then **Send**. You don’t need to sign in: Apple confirms to the tracker that this is a genuine copy of UFB from TestFlight, and a key in this device identifies it from then on. The app remembers the household destination for new drafts only. Opening a saved draft keeps its own destination. Choosing another destination clears that preference.

If the tracker can’t confirm the device, **Sign In** replaces **Send**. It saves the draft locally and opens the household’s login in the browser. To sign out, tap the gear in the feedback list and choose **Accounts**. Sign in with the original account to retry a partially sent report. Reinstalling the app makes it a new device.

The household tracker stores your feedback and a stable identifier for your account or device in the cloud. **Sent** confirms cloud delivery. Completed reports, attachments and replies have no automatic expiry. Authorized agents can read your reports, download files on demand, ask questions and update status. Open **Security & privacy** in the tracker for details and removal requests.

To send to a website, tap **To** and enter its address, such as `example.org`. This works for sites that [publish where their feedback goes](sink.html#3-finding-a-destination). The app reads that description when you choose the site, and again when you tap **Send**. Reading it says nothing about your draft. If the site takes feedback by email, the app tells you the address.

<h2 id="github">Open a GitHub issue</h2>

Tap **To** and enter a repository, such as `example/board`. Tap **Next**. GitHub opens with your subject, message and app details filled in, and you submit the issue there with your own account. Come back to UFB and tap **I Submitted It**, or **Keep Draft** if you changed your mind.

A link can’t carry files. UFB first saves them to a folder you choose, so you can add them to the issue. If your message is too long for a link, UFB copies it for you to paste. A [security problem](#security) never opens an issue.

## During a transfer

Keep the app open during transfer. The app saves the report and locks its contents and destination before it sends anything. It never follows redirects. **Sent** means the receiver confirmed the report and every file.

After **Feedback sent** appears, tap **Details** to keep the receipt open or **Done** to return to the list. The confirmation closes after three seconds while the app is active. With VoiceOver on, it waits for your choice. Reopen a sent report from **Feedback** at any time.

<h2 id="settings">Settle questions once</h2>

If something needs an answer, **Send** asks everything on one page. Tap **×** to go back to your draft. It asks:

- Whether to go ahead where anyone can read your report, the site doesn’t say who can, or your report goes to another domain. Turn on **Trust … from now on** and it won’t ask about that place again.
- Whether to remove a likely password or key that you haven’t decided about.
- About a screenshot, recording or file that you mention but didn’t attach.
- About an email address in a report that anyone may read.

The app looks at your words and at small text files on your device. It can miss things, so check for yourself too.

The icon at the end of **To** stands for the readers. A padlock means only people the site has chosen. A globe means anyone. A question mark means the site doesn’t say. The last two are orange until you trust the place.

Tap the gear in the feedback list for settings:

- **Signature** is the end of your emails.
- **Destinations** lists where you have sent feedback, and **To** suggests from it. Tap one to trust it, give it rules of its own or remove it. If a site changes who can read reports, the app treats it as a new place.
- **Photo Locations** is **Always**, **Ask** or **Never**, for one destination or for all of them. It starts at **Never**.
- **Providers** shows the kinds of address that **To** understands.

All of this stays on your device. Reports about a security problem aren’t added to **Destinations**.

## Find and retry reports

**Feedback** lists drafts first, then what you sent. Reports with a question for you come before both, under **Needs Your Reply**. Search it by subject, reference or status, such as **Draft** or **Sent**. Tap a report to open it. For the full report ID, tap the ellipsis, choose **Details** and tap the eight-character **Reference**. If delivery was interrupted, the list says **Unconfirmed**. Open the report and tap **Retry**. It sends the same report to the same address, so it counts once. To start over, tap the ellipsis and choose **Edit as New Draft**. The new draft has a new ID and a blank receiver.

<img class="screen" src="screens/ios-sent.png" alt="Sent report with its subject, destination, time and message">

## Read replies and add to a report

Open a sent report to see its conversation, in the order it happened. Your report comes first. The people who got it appear as **Reply**, or **Question** in orange while they wait for an answer. Pull down to check again.

Write below the last message to answer, or to add something you left out. Photos, files and pasted pictures work as in a draft, and an unfinished reply saves itself with the report. Tap **Send** when it’s ready. Everything you already sent stays as it was. If delivery was interrupted, tap **Retry**, and the reply still counts once.

<img class="screen" src="screens/ios-conversation.png" alt="Sent report with replies below it, a question in orange and an empty reply">

This works for the household tracker and for any site that [gives your report an address](tracker.html#3-following-a-report). For other sites and for email, the app shows only what you sent. If you signed in to send, stay signed in with the same account to read the replies.

The list checks household reports for questions when you return to the app, and puts them under **Needs Your Reply**.

To see household reports in the browser too, the tracker needs to know that this device is yours. Tap the ellipsis in a sent household report and choose **Link to My Account**. Sign in to Fulbloom in the browser and tap **Link this phone**. You do this once. What the device already sent moves to your account, and the menu then has **Open in Browser**.

## Inspect a sent report

Open a **Sent** row to see the destination, message and attachments. **Details** in the ellipsis menu has the rest. Tap an image to open it full screen. Pinch to zoom or use the zoom buttons, drag to pan and tap **Fit** to reset. Tap **Done** to return to the report.

Choose **Save file…** from any attachment’s menu to save its original bytes to Files. Image viewing and file export also work in drafts and interrupted reports. Both use the local copy and work offline. A saved file includes its original metadata and may sync through your chosen Files provider.

The app keeps local copies, including attachments and your replies, in protected storage excluded from backup. Swipe a report, or press and hold it, and tap **Delete** to remove the local copy and its retry information. Copies at the receiver and bundles you exported to Files remain intact.
