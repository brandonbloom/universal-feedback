# Changelog

## Unreleased

These changes are in the alpha source builds. An installed app may have a different set of features. See the [roadmap](roadmap.html) for work still under consideration.

<!-- Add user-visible changes at the top of Unreleased. At release, combine related entries into a short summary under the shipped component, version and date. Leave unshipped changes in Unreleased. Keep releases newest first. -->

- **Send to any private tracker from the [iPhone app](ios.html#private-trackers).** Enter its address in **To**. The app used to know only one.
- **Make the iPhone app [your own](swift.html#app).** The Swift SDK's new `UFBApp` library is the whole app, under your name and for your tracker.
- Xcode can add the Swift SDK by its address on a Mac with Git LFS. The download used to fail.
- **The Go command is now `ufb-server`.** It keeps `sink`, `serve`, `mcp`, `tracker` and the commands for report files. If an MCP host starts `ufb mcp`, change it to `ufb-server mcp`. Flags are written with two dashes, such as `--port`, and one dash still works. Building it needs Go 1.26.
- **Send feedback from the [command line](cli.html#send-and-follow)** to a site, a private tracker or GitHub Issues, and follow it there. `ufb` is now written in Swift and sends with the same code as the apps. On a Mac, it can send as the installed app, so a private tracker knows it.
- **Send feedback to [GitHub Issues](web.html#github).** Choose a repository in the [browser extension](extension.html) or [Bundle Studio](web-app.html), or set `delivery.github` in the web SDK. The [iPhone app](ios.html#github) can do it too. GitHub opens with the issue filled in, and you submit it there. The [Mac app](macos.html#github) sends the issue itself if you’re signed in with GitHub’s `gh` tool, and shows the comments. **Feedback** on this site now works this way too.
- **Send without a sign-in from an app that a receiver knows.** The [Swift SDK](swift.html#app-proof)'s `AppProof` proves with Apple's App Attest that a report comes from a genuine copy of your app.
- **Add the [Swift SDK](swift.html) by this repository's address.** Swift Package Manager finds it without a local copy.
- **A feedback form for [iPhone, iPad and Mac apps](swift.html#form).** The Swift SDK's new `UFBUI` library has the form that UFB's own apps use, with pictures between paragraphs, comments, privacy marks and drafts that save themselves. The Swift SDK now needs iOS 17 or macOS 14. Apple TV still needs tvOS 15.
- **Connect an AI agent to the private tracker** in `relay/`. Claude, ChatGPT and other MCP clients can list and read your reports, see their pictures, and send or reply as you. The team’s agents can also ask questions and update status.
- The operator of the private tracker in `relay/` sees everyone’s reports on its web page, and can switch to just their own. Everyone else still sees only theirs.
- **The [browser extension](extension.html#settings) and [Bundle Studio](web-app.html#settings) remember your choices.** Settings, behind the gear, has your signature, your destinations and a rule for photo locations. You can trust a place so **Send** stops asking about it.
- **The [iPhone app](ios.html#settings) remembers your choices.** Settings are behind the gear in the feedback list. **To** shows who can read your report, and you can trust a place so **Send** stops asking about it. Photos lose their location unless you say otherwise. Likely passwords are underlined as you write.
- **Read replies and add to a sent report in the [iPhone app](ios.html#read-replies-and-add-to-a-report).** The conversation reads like an email thread, with a reply box at the end that takes photos and files.
- **The [iPhone app](ios.html#save-or-send) always saves your draft.** Closing keeps it without asking. **Delete Draft** is in the menu beside **Send**.
- **The [Mac app](macos.html#settings) remembers your choices.** Settings has a sidebar and lists your destinations. App details and photo locations each follow a rule: **Always**, **Ask** or **Never**. App details now come along unless you say otherwise, and photos lose their location. Likely passwords are underlined as you write, and **Send** asks everything in one panel.
- **[Install the Android SDK](android.html#install) as a package.** Gradle gets an exact version from a GitHub release, starting with 0.1.0. The TV screen is a package of its own. Since 0.1.1 it also opens with a picture that the app took.
- **A tidier [iPhone app](ios.html).** The feedback list separates drafts from what you sent. A draft shows **To**, **Subject** and the message as in a mail app. Problems appear right under the top bar. Buttons use the system’s glass, and **Save** replaces **Send** where the app can’t send. The “Sent with UFB” line is now an email [signature](ios.html#email) that you can edit.
- On a TV, app details are behind a **Details** button in the feedback screen and no longer sit beside **Send**.
- **Feedback on a TV.** The [Android](android.html#tv) and [Swift](swift.html#tv) SDKs have a ready-made screen for Android TV and Apple TV. It works with a remote, takes dictation and includes a picture of the app, which people can remove.
- The private tracker in `relay/` can take reports from an app’s own server, for a TV where nobody signs in. The server’s token can only send.
- **Add to feedback you already sent** in the [Mac app](macos.html#history). Write, attach, capture, paste or drop into an open report, or add details you left out the first time. The original stays as you sent it. Its pictures and files are there to look at again.
- **The [Mac app](macos.html) edits drafts in the feedback window.** A draft opens beside the list and can pop out into its own window. Emails end with a [signature](macos.html#email) you can rewrite or leave out. Comments on a picture sit beside it as a list with numbered pins. Problems appear just left of the button, and **Save** takes over where the app can’t send. Reports that wait for your answer come first in the list.
- **Drafts save themselves** in the [web composer](web.html#drafts) and the [browser extension](extension.html#drafts), with their files. Close the form or popup and open it again to continue. The extension keeps several drafts and always lists the last ten messages you sent.
- **Everything is added from one row.** In the web composer, extension and Bundle Studio, **From**, the email signature and the optional details a site asks for are beside the paperclip and camera, or in the **+** menu there. The menu beside **Send** is only about sending.
- The [web composer](web.html), [browser extension](extension.html) and Bundle Studio warn about a photo or video only if it says where it was taken. In the composer and extension, problems now sit beside the button that fixes them. **Edit as new draft** changes a report after a failed send, and **Delete draft** discards one. Captions that explained the form are gone.
- A conversation in the private tracker in `relay/` reads like an email thread, with each message’s pictures and files in place. Its reply box takes files, with or without words.
- The private tracker in `relay/` takes files with a reply, so people can add to a report after sending it. `ufb tracker` numbers them after the report’s own files.
- **The website is easier to get around.** The sidebar lists the sections of the open page, every section has its own link, and code examples have a **Copy** button. Search marks what it matched. The home page shows the app.
- The private tracker in `relay/` has a new look. The list stays beside the open report, questions that wait for you come first, and you can search. Pictures appear where the message puts them, and times are in your time zone.
- **`audience` is now `visibility`** in the [site description](sink.html#32-who-can-read-a-report), every SDK, `ufb sink --visibility` and the MCP tools. Rename it in your `ufb.json` and in `delivery` for the [web composer](web.html). The old name is ignored, so composers would say that the site hasn't said who can read reports.
- **Shake to give feedback.** Apps can add it with the [web](web.html#shake), [Swift](swift.html#shake) and [Android](android.html#shake) SDKs. It’s off unless an app turns it on. Try it on a phone in [Little List](demo.html).
- The [Android sample](android.html#android-embedding) opens feedback in its own screen, keeps an unfinished message, suggests the task status without including it, and follows the system’s dark theme.
- **[Bundle Studio](web-app.html#drafts-save-themselves) always saves your draft.** It comes back with its files when you open the page again, and so does what you sent. **Save draft** and the checkbox for saving are gone.
- **Add to feedback you already sent.** In [Bundle Studio](web-app.html#find-a-recent-report), attach, capture, paste or drop files into a reply, or add details you left out the first time. Each addition joins the conversation, and the original stays as you sent it.
- **[Bundle Studio](web-app.html) looks and works more like the Mac app.** The draft comes first, with one short bar above it. A destination’s address and privacy details sit behind one button in **To**. Problems appear beside the button that fixes them, which says **Retry** after a failure and **Save** where Studio can’t send. Command-Return or Control-Return sends. **Recent** has **Drafts** and **Sent**. A report you sent to the local demo opens as you wrote it, with pictures in place and replies as a conversation.
- **A calmer [web composer](web.html) and [browser extension](extension.html).** **To**, **From** and **Subject** line up, files and capture are buttons beside **Send**, and problems appear beside the button that fixes them. **Send** waits until there is something to send, and Command-Return or Control-Enter sends. **Save** takes over where the extension can’t send. The last line of an email is now a signature you can remove in place.
- **Say who a report is from.** Type a name or choose **Anonymous** in the [iPhone](ios.html#from) and [Mac](macos.html#from) apps, the [web composer](web.html#from), the [browser extension](extension.html#destination) and [Bundle Studio](web-app.html). The **From** line stays hidden until it matters.
- **Sign in from iPhone.** If a website asks who is writing, the [iPhone app](ios.html#from) opens its login in your browser. **Accounts** lists every sign-in. The household tracker’s own sign-in page now opens there too.
- **[Install the web SDK](web.html#install) as a package.** Each version is attached to a GitHub release, starting with 0.1.0, so an app can depend on an exact one instead of copying files.
- The [sink spec](sink.html#32-who-can-read-a-report) explains **visibility**: who can read a report, what private and public promise, and what happens when a site changes from one to the other. The [tracker spec](tracker.html) covers replies.
- The [Swift SDK](swift.html#sign-in) can sign in to a receiver that asks who is writing, as the [identity spec](identity.html) describes. The household tracker's check of a phone follows that spec too. iPhone builds from before this keep working.
- The [report format](sink.html) has an optional `from` field, for a name or `anonymous`. The [identity spec](identity.html#51-the-from-line) describes a **From** line that stays hidden until it matters.
- The new [identity spec](identity.html) says how a receiver can ask people to sign in, or require it, and how an app can prove that it is genuine. Most receivers need neither.
- **[Quick Feedback](macos.html#quick) on the Mac.** Click the menu bar icon or press ⌥⇧⌘F. The screen freezes, and you can write, click windows and drag over areas in one small form. Hold Option to record. **New Feedback with Screenshot…** is gone.
- The Mac menu bar icon shows an unsent draft, a waiting reply, a running recording and a delivered report. Answer the team’s questions from its menu. **Open…** is now **Show All Feedback**, and **Clear…** moved into that window.
- In the [Mac app](macos.html#email), **Open Email** closes the composer and keeps the report under **Sent feedback**. **I Sent It** is gone. If your mail app can’t take files, the composer names them first.
- **To** puts the best match first in every app. On the Mac it shows the rest of the match in gray. Press Tab to take a suggestion. A finished address no longer brings back the whole list.
- **Report a [security problem](security.html) privately.** Choose **Security problem?** in the browser extension or Bundle Studio, or **This Is a Security Problem** in the [Mac](macos.html#security) and [iPhone](ios.html#security) apps. UFB finds the site’s private contact in its `security.txt` or `ufb.json`. A web form can name its own with `delivery.security`.
- **To** is a text field in the [Mac](macos.html#email) and [iPhone](ios.html#email) apps, the [browser extension](extension.html#destination) and [Bundle Studio](web-app.html). Type an email address, or pick a suggestion such as someone you wrote to recently.
- The [Mac](macos.html) and [iPhone](ios.html) apps save and send the new [report format](sink.html). On iPhone, enter a website to send feedback where the site asks for it. Sent reports on the Mac show the receiver's status and replies. Update the receiver with the app: `ufb serve` on the Mac, or the household tracker for the iPhone.
- The older format is gone. `ufb serve` keeps every report in `--dir` and no longer has `--db` or the `/ufb` address, so a database from an earlier version stays on disk unread. The Python receiver, `python -m ufb` and the Python modules other than `report` and `sink` are gone too.
- The older types are gone from the [Swift SDK](swift.html).
- The private tracker in `relay/` follows the [sink](sink.html) and [tracker](tracker.html) specs. A message is safe before its files arrive, reporters can write or remove a report at any time, and `ufb tracker` names files by number.
- The [Android SDK](android.html) writes and sends the new [report format](sink.html) with `Report` and `Client`. It can follow, answer and remove tracked reports. `Draft`, `SendChecks` and the older bundle are gone.
- The [Mac](macos.html#email) and [iPhone](ios.html#email) apps can email anyone too. Your mail app opens an ordinary email with your files attached, and sends it from you.
- The [Swift SDK](swift.html) writes and sends the new [report format](sink.html) with `Report`, `Site` and `Connection`. It can follow, answer and remove tracked reports. `SendCheck` is gone. The older types stay until the Mac and iPhone apps move.
- **Send feedback to anyone.** In the [web composer](web.html#email), the [browser extension](extension.html#email) and [Bundle Studio](web-app.html), enter an email address and choose **Write email**. The recipient gets an ordinary email with your files attached. They don't need to know about UFB.
- The [web SDK](web.html), the browser extension and Studio write, send and open the new [report format](sink.html). **Save a copy** replaces **Save bundle**, and a report without files is a Markdown file. They no longer open older bundles.
- `present` takes `fields`, `delivery` and `form`. `client`, `app`, `component`, `reportingApp` and `sendChecks` are gone, along with `web/client.js` and `ReportBuilder`. Use [report and sink](web.html#custom) for your own composer.
- `ufb serve` takes the new format at `/feedback` and keeps each report as a [folder](receiver.html#serve). Update and restart yours to keep receiving feedback from the docs and the extension.
- The [sink spec](sink.html) covers comments on pictures, videos and pages. It also says how to read an email as a report, which is optional.
- The [Go SDK](go.html), [CLI](cli.html) and [MCP server](mcp.html) write and send the new [report format](sink.html): one Markdown file, alone or in a ZIP with its files. They no longer read the older bundle. The native apps and SDKs move next.
- The [Python SDK](python.html) can write, read and send the new format with its `report` and `sink` modules.
- The [browser extension](extension.html#browsers) has one guide for every browser, with a compatibility table.
- `ufb sink --tracker` runs a [receiver](receiver.html) on your own computer where you can follow, answer and remove reports.
- The [browser extension](extension.html) uses the redesigned composer. Write between pictures, answer what the site asks for, and choose **Change** to send to another site. The tab screenshot is now a suggestion that stays out until you add it.
- Choose **Cover details…** in a picture’s menu to black out private parts, in the web composer and the extension. If delivery fails, choose **Edit** to change the report before trying again.
- Sites can publish a form, who can read reports and a privacy link in their [description](sink.html).
- [Bundle Studio](web-app.html) has the new composer. Write between pictures, check the **To** line, and answer the details a site asks for. The app, component and trace ID fields are gone. Details in a bundle you open are kept.
- In the [web composer](web.html#narrative), write before, between and after pictures. The order is saved in the message. Undecided suggestions are left out without a prompt, unless the app marks one as important.
- Apps can [ask for details](web.html#form) in the web composer, with fields that depend on earlier answers.
- **Subject** replaces **Title**. Update SDK calls, manifest fields and MCP inputs from `title` and `titleSource` to `subject` and `subjectSource`. Use `--subject` with the Go CLI. Upgrade receivers before sending the new fields.
- The docs and screenshots follow your system appearance. See the [iOS guide](ios.html) for draft and sent previews.
- The web confirmation closes automatically. Select the feedback number to keep it open and see the reference.
- The embedded [feedback form](web.html) groups the page name and version under **Include app details**. Clear it to leave them out.
- Drop files onto the [feedback form](start.html) to attach them. Review the files in your draft and remove any you want to leave out before sending.
- Search the docs with **⌘K** or **Ctrl+K**. Use the arrow keys to move among results. Queries stay in your browser.
- Start a draft with **Compose Feedback** in Siri or Shortcuts on [Mac](macos.html) and [iOS](ios.html). Review any dictated text before you send.
- [Bundle Studio](web-app.html) shares its writing and attachment controls with the web composer. Click outside the embedded composer to close it. If your draft has unsent changes, you can keep editing.
- Sites can use a [signed-in session](web.html#sender) to associate a report with your account. A developer can opt into local sender recognition on a private test machine.
- In the [Mac app](macos.html), use the arrow beside **Send** or **Retry** to save a draft or export a bundle. You can save even when the destination is unavailable.
- In the [web composer](web.html), choose **Annotate page** to comment on an element or drag over an area. On sites that enable design suggestions, preview changes to text, color and spacing. You can edit or remove each suggestion before sending.
- The [browser extension](extension.html) gives the message more room. When the site supplies a name, you can check it alongside the address.
- Use Command-Tab to return to an open feedback window on the Mac. Choose **New Feedback with Screenshot…** in the menu bar to start a separate draft with the display under the pointer.
- On Mac, review a suggested screenshot in the draft. Choose **Exclude** to leave it out. If you leave the default selection unchanged, the app asks before sharing it.
- The [iOS app](ios.html) saves a recovery copy while you edit. If you cancel with unsaved changes, you can keep editing, save the draft or discard the changes.
- The [iOS app](ios.html) shows a count of unanswered questions for supported reports. Open the report and follow the link to answer in the tracker.

## Web SDK 0.3.1 (2026-12-25)

[Install it](web.html#install) as a package.

- App details are out of the way in your site’s own form. They’re listed by name under **Privacy controls**, where people can leave them out.

## Web SDK 0.3.0 (2026-12-25)

[Install it](web.html#install) as a package.

- **Change your code:** in `openEmail`, `signature` takes the place of `mention`.
- **[Fewer questions](web.html#checks) in the form.** Likely passwords are underlined as you write, with **Remove** and **Keep**. Photos lose their location unless you put it back. **Send** asks everything in one panel.
- The form works on pages without HTTPS, such as an app on your home network.
- Typing in the form doesn’t set off your page’s keyboard shortcuts.
- Long app details no longer squeeze their label.
- On a page that is always dark or always light, [the form matches it](web.html#match-your-site).

## Web SDK 0.2.0 (2026-12-25)

[Install it](web.html#install) as a package.

- **Change your code:** `audience` is now `visibility` in `delivery`. The old name is ignored, so a public form would lose its warning.
- Drafts [save themselves](web.html#drafts) in your site’s browser storage for 30 days.
- Optional details from your `form` are added from the row beside **Send**. Mark one `important: true` to show it from the start.
- The form has a new look, and problems appear beside the button that fixes them.
- People can say who they are in [**From**](web.html#from).
- `@fulbloom/ufb/shake` opens the form when someone [shakes a phone](web.html#shake).
