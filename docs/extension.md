# Browser extension

The extension provides a [standalone composer](model.html#feedback-entry), even on sites without a feedback form. Open the page you want to comment on. Select a passage first if you want to quote it. Choose **UFB · Save feedback** from your browser’s extensions menu. It works in Chrome, Safari and other [browsers](#browsers).

In **To**, enter `owner/repo` or paste a [GitHub repository link](destinations.html#github-issues). UFB recognizes the repository locally. You can save a bundle or change destinations. Creating GitHub issues is unavailable.

<img class="screen" src="screens/popup.png" alt="Extension popup with a local draft and destination lookup">

<h2 id="browsers">Browser compatibility</h2>

Every browser runs the same extension.

| Browser | Needs | Status | How to get it |
| --- | --- | --- | --- |
| Chrome and Chromium on a computer | Version 114 | Tested in Chromium | [Load it unpacked](contribute-web.html#build-and-test-chromium) |
| Edge, Brave and other Chromium browsers on a computer | Chromium 114 | Expected to work, not tested | [Load it unpacked](contribute-web.html#build-and-test-chromium) |
| Safari on Mac | Safari 17, macOS 14 | Builds, not tested yet | Comes with the [macOS app](macos.html) |
| Safari on iPhone and iPad | iOS or iPadOS 17 | Builds, not tested yet | Comes with the [iOS app](ios.html) |
| Firefox | | Not supported yet | |

In Safari, open the UFB app once, then turn on **UFB · Save feedback** in Safari’s extension settings. A few things can differ there:

- **Screenshots.** If Safari can’t capture the tab, take a screenshot yourself and attach it with the paperclip.
- **Sending.** If Safari blocks delivery, save a copy and send it from the [web app](web-app.html).
- **Saving a copy.** Older versions, such as Safari 17, have a [bug](https://bugs.webkit.org/show_bug.cgi?id=226440) that can stop the popup from saving files. Update Safari if nothing downloads.
- **Drafts and history.** These stay in the extension. The UFB app can’t see them, and the popup can’t read the app’s drafts or credentials.

## Send a report

The popup uses the same composer as the [web SDK](web.html).

1. **Check To.** The popup asks the open site where it takes feedback and shows who can read reports: a padlock means private, a globe means public, and a question mark means the site hasn’t said. Select it for the name, the exact address and the privacy policy. Type in **To** to [send it somewhere else](#destination).
2. **Say what happened.** You can [write between pictures](web.html#narrative). Paste an image, drop files onto the popup, or use the paperclip and camera beside **Send**.
3. **Look at what’s suggested.** On supported pages the popup offers a screenshot of the tab and any text you selected. Choose **+** to include one or **×** to leave it out. Anything you don’t decide on stays out.
4. **Cover private details.** Open a picture’s menu and choose **Cover details…**. Drag over anything you don’t want to share, or choose **Add a box** and move it with the arrow keys. The covered copy replaces the original in your draft.
5. **Check what’s marked.** A likely password or key is underlined as you write. Point at it or tap it, then choose **Remove** or **Keep**. A black bar stands for something removed. Photos lose the place they were taken, and a small bar on the picture can put it back.
6. **Answer what you like.** A site can ask for details, such as the steps you took. Every answer is optional. Details filled in for you, such as your browser, collapse into one line that you can change or leave out.
7. Choose **Send**, or press Command-Return or Control-Enter. The popup closes by itself. Select the number in **Feedback #1 sent** to see what you sent and copy its reference.

**Send** goes ahead unless something needs a look. One panel then asks everything together: a site you don’t trust yet where others may read reports, a password you haven’t decided about, a screenshot you mention that isn’t there, or something the site marked as important. Choose **Trust** in the panel to stop the question about that site.

If delivery fails, choose **Retry** to send the same report again, or **Edit as new draft** to change it. An edited report is a new one, so the site could receive both.

To keep a copy without sending, choose the arrow beside **Send** and then **Save a copy**. Check your downloads before closing the popup. A report holds up to 16 files totaling 128 MiB. A site may accept less.

<img class="screen" src="screens/capture.png" alt="Extension popup with a screenshot in the message">

<h2 id="destination">Choose where it goes</h2>

A site can suggest where to send feedback. You decide. **To** is a text field. Click it and type to replace the destination, or pick a suggestion.

- **Anyone's email address.** It’s ready as soon as the address is complete. The recipient doesn't need to know about UFB. See [Send an email](#email).
- **Another site.** Type its address, such as `example.org`, and press Return. The popup asks that site where it takes feedback, without sending your draft. The site must allow the extension to read its [description](sink.html).
- **The open page’s site.** Pick it from the suggestions to go back.
- **Somewhere you sent feedback before.** [Your destinations](#settings) are suggestions too.
- **Nobody.** Choose the arrow beside **Send** and then **Save a copy** to share the file yourself. If the popup can’t send to the place you chose, such as a GitHub repository, **Save** takes the place of **Send**.

Your answers come along when you switch. Any that the new site doesn’t ask for move under **From your draft**, where you can clear them.

If you found a security problem, open the details at the end of **To** and choose **Security problem?** to [report it privately](security.html).

The name and visibility are the site’s own claims, so check the address before sharing private details. If a site doesn’t say who can read reports, the popup tells you.

The lookup sends no page path, query, cookies or draft, and skips private windows. If the page changes while the popup is open, the popup won’t send the report.

A site can ask for details. The ones it calls important are in the draft from the start. The others are buttons beside the camera or in the **+** menu.

To add your name, choose **+** and then **From**. Type any name or choose **Anonymous**. The extension can’t sign in to a site. If a site needs that, save a copy or enter an email address.

<h2 id="email">Send an email</h2>

Choose **Open email**. A short message opens in your mail app, addressed and ready to send. With files, the popup downloads `feedback.eml`, a draft with the files attached. If your mail app doesn't show the files, attach them yourself.

The recipient sees an ordinary email from you, with your email address. The gray end of your draft is your signature. Choose the **×** beside it to leave it out this time. **Signature**, in the **+** menu, brings it back. Change the words or stop adding them in [Settings](#settings).

<h2 id="drafts">Come back to a draft</h2>

The popup saves your draft in this browser as you write, with its files and where it was going. Suggestions you haven’t included stay out.

Open the popup on the same site within a day and the draft is there. Drafts for other sites, older ones and ones you saved as a copy or opened as an email wait behind the clock at the top. Choose **Resume** to continue one.

The pencil at the top starts another draft and keeps this one. The trash can deletes this one. Sending a draft also removes it. Private windows don’t keep drafts.

<h2 id="history">Look back at what you sent</h2>

The clock at the top also lists the last 10 messages you sent, emailed or saved as a copy, with their subject, date, number of files and where they went. It doesn’t keep the files, or anything you marked as a security problem. **Clear history** empties the list, but not your [destinations](#settings).

### When giving feedback on the UFB docs

On the [hosted documentation](https://ufb.brandonbloom.name/) and the local docs at `localhost:8787` or `127.0.0.1:8787`, **Send** goes to the collector at `127.0.0.1:57704/feedback` on the browser’s device. The popup never probes the collector. If the local collector is unavailable or the browser denies access, **Save a copy** still works.

To see reports in the local receiver, choose the clock at the top and **Open local Studio**. The extension’s feedback history and Studio’s sent reports are separate.

## Settings

Choose the gear at the top. Every change counts at once.

- **Signature** is the text at the end of your emails, and whether new emails have it.
- **Destinations** lists where you sent feedback, with the date and who can read it. Select one to trust it, give it its own rule for photo locations, or remove it.
- **Photo locations** says what happens to the place a photo or video was taken: **Always** include it, **Ask** at Send, or **Never**, which is the rule to start with. A destination can have its own rule.
- **Providers** lists the kinds of places **To** understands.

Trust belongs to an address together with who can read reports there. If a private site becomes public, the popup asks again. Settings stay in this browser, and a private window forgets them when it closes.

## What stays private

Opening the popup grants temporary access to the active tab on supported pages. The extension uses the scripting permission to check the top page’s selection once. It skips private windows, form fields, editable regions, elements marked `data-ufb-private` and selections over 16,384 UTF-16 code units. It never reads the clipboard. Included text is saved as a plain UTF-8 file named `selection.txt`. Covering part of a screenshot leaves this text unchanged.

The extension requests access to the active tab. It does not automatically include the page address, page title or browsing history. Those details can still appear in your text or screenshot. Covering details replaces pixels in the saved image. The report contains no uncovered original. Earlier downloads and the original webpage stay unchanged.

A marked password stays in the report unless you remove it, and the popup can miss one. Nothing inside a picture is found or covered for you. If you can’t check or cover the image confidently, leave it out. Save the unencrypted file somewhere you trust.

## Share a screenshot with the docs composer

When the composer requests a screenshot, open **UFB · Save feedback** in the browser toolbar within one minute. The popup shows the screenshot and the page that asked. Choose **Cover details…** if you need to, then **Share with page** or **Don’t share**. Check the attachment in the composer before sending. Closing the popup without sharing lets the request expire.

All scripts on the receiving page can read and save the reviewed PNG. The extension shares no selected text, note, subject, video or feedback history. Each image needs a new request and confirmation. The page cannot trigger capture.

In addition to active tab access, the extension requests permission to run a content script on ufb.brandonbloom.name, localhost and 127.0.0.1. Your browser may ask for permission to read and change data across each host. The manifest filters injection to the documentation over HTTPS and local HTTP pages on port 8787. The script checks these limits again before responding. Reload the page after enabling access. If the bridge or capture is unavailable, attach an image manually or save a copy.

Composer integrations import `extensionAvailable()` and `requestScreenshot()` from `web/bridge.js`. The first resolves to a boolean within about 300 ms. Treat this as a hint because page scripts can imitate responses. The second resolves to a PNG File or rejects on cancellation, a competing request or timeout. Show toolbar instructions while waiting and keep manual attachment available.
