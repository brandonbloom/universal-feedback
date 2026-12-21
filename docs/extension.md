# Browser extension

The extension provides a [standalone composer](model.html#feedback-entry), even on sites without a feedback form. Open the page you want to comment on. Select a passage first if you want to quote it. Choose **UFB · Save feedback** from your browser’s extensions menu. The popup works in Chromium browsers and [Safari](safari.html).

<img class="screen" src="screens/popup.png" alt="Extension popup with a local draft and destination lookup">

## Send or save a report

If the site lists an [email destination](discovery.html#email), check **To** and choose **Save email draft**. Open `feedback.eml` in your mail app. Check the sending account and the attached bundle before sending. If your mail app only displays the file, choose **Save bundle** and attach it to a new message instead.

1. Write a note or choose evidence. On supported pages the popup suggests selected text and a screenshot of the visible tab. Choose **Include** or **Exclude** beside each suggestion. When both appear, **Include all** and **Exclude all** apply to both. The screenshot starts selected in memory. Choose **Exclude** to leave it out or **Include** to mask it and allow saving it with the draft. If you leave the default unchanged, **Send checks** requires **Send with screenshot** or **Save with screenshot**. Selected text stays out until you include it.
2. Check the screenshot for names, messages and other private details. Drag across the preview to cover an area in black. Repeat as needed. Excluding and re-including the screenshot preserves masks. To start over, choose **Remove screenshot** and then **Capture visible tab**. Masking the image leaves the selected text unchanged.
3. Paste an image into the message, drop files onto the open popup or choose **Attach files**. Check the names and previews. Choose **Remove** beside a file to leave it out. Each attachment includes the original filename and all its bytes, even if only part of the text is shown. Masks apply only to the tab capture. The bundle holds up to 16 files totaling 128 MiB, including the screenshot, selected text and video. The destination may accept less.
4. For a recording, choose **Add video** and select an MP4, WebM or MOV file. Check the entire clip, including sound. Screenshot masks do not affect videos. To record a screen, use the [web app](web-app.html).
5. Check the recipient above **Send**. Choose **Send** to deliver the report, or **Save bundle** to download a copy without submitting it. The suggested filename uses your subject when possible, such as `search-failed.ufb`, and falls back to `feedback.ufb`. Check the download before closing the popup. Closing discards unsaved changes. If a suggestion is undecided or the note mentions missing evidence, **Send checks** lets you **Cancel** to edit or **Continue** without the missing or undecided items.

<img class="screen" src="screens/capture.png" alt="Extension screenshot preview with masking controls">

## Keep a draft on this device

On a trusted device, choose the arrow beside **Send**. **Save Draft** keeps one editable copy in this browser and closes the popup after the save succeeds. **Autosave this draft** keeps that copy up to date as you edit. Wait for the saved status before closing. If storage is unavailable, download a bundle instead.

The copy includes the subject, note, included text, included screenshot with its masks, attached files and any chosen video. A screenshot selected only by default stays out of saved drafts, including autosaves. Excluded and undecided suggestions stay out. Autosave can store an image as soon as you include it, so mask sensitive areas before enabling autosave. Saving a draft skips Send checks and contacts no destination.

Choose **Open…** and **Resume saved draft**. This restores the saved choices and autosave setting without mixing in suggestions from the new page. Find the destination again if needed. Turning autosave off saves the draft once and stops further updates.

The draft stays until replaced, deleted or cleared by the browser. Choose **Open…** and **Delete draft** to remove that copy. This leaves the open draft, downloads and feedback history alone. Draft storage is unavailable in private windows.

## Open recent feedback

If you want a local record, choose the arrow beside **Send** and select **Keep the last 10 sent and exported notes, subjects and recipient sites on this device** before sending or saving. Choose **Open…** and expand an entry to read it. If you enabled export history alone, opt in again to include sent reports. Sent entries identify the recipient by origin. A download request only records an attempted export. Check your downloads for the actual files. From the list or an expanded entry, choose **Back to draft** to write a message or resume editing. Your unfinished subject, note and evidence stay in the popup.

On a shared device, leave history off. The browser can store the subject, note, date, recipient origin and whether you included a screenshot, selection or video. It never adds the selected passage to feedback history. Open the downloaded bundle in Studio to inspect the files. Turning history off stops new entries. **Clear feedback history** removes existing entries and leaves downloaded files alone.

## Check the recipient

When you open the popup on a supported HTTPS site, it checks the site’s feedback address. The lookup contacts the site without your draft, page path, query or cookies. It skips private windows. The popup selects the first compatible method that needs no sign-in and shows the recipient’s origin above **Send**. Expand the address to see the exact endpoint and how the report will travel. A site can supply organization and destination names. These labels are unverified. Check the address itself before sharing private details. Adding files can change which method is available. Only **Send** submits your report.

**Send checks** asks you to check the recipient before sharing selected text, screenshots or video with a site. It combines these reminders with the site's own [checks](discovery.html#send-checks). **Cancel** returns to editing. **Continue** shares only the items included in the draft. Simple forms receive screenshots as ordinary files. A resumable destination also receives their screenshot label.

If the page changes or you resume a saved draft, use the refresh button (**Find destination**) to check again. Check the new address before sending. If delivery fails, keep the popup open and retry without editing to reuse the same report ID. Editing creates a new report. If the site requires sign-in, blocks delivery or offers no compatible method, save a bundle to share later through the [web app](web-app.html).

Choose the number in **Feedback #1 sent** to open the reference. The confirmation stays open while you read the reference or hover over it. Otherwise it disappears after three seconds with the tab visible. The number counts sends in this popup and continues across openings if you opt into history. Copy the reference or choose **Full** to see the complete value. The popup labels a reference **from your draft** when the destination gives no usable receipt or the docs integration keeps its response private. The recipient may use a different reference. The popup does not save references in history.

### When giving feedback on the UFB docs

On the [hosted documentation](https://www.brandonbloom.name/universal-feedback/), the popup checks the project’s published destination. On the local docs at `localhost:8787` or `127.0.0.1:8787`, it uses the local preset. **Send** posts to the collector at `127.0.0.1:57704/ufb/form` on the browser’s device. This destination skips the unfamiliar recipient reminder. The popup never probes the collector. If the local collector is unavailable or the browser denies access, **Save bundle** still works.

To see reports in the local receiver, choose **Open…** and **Open local Studio history**. Choose **Restore saved draft and receipts** if you previously chose to remember them. The extension’s feedback history and Studio’s sent reports are separate.

## What stays private

Opening the popup grants temporary access to the active tab on supported pages. The extension uses the scripting permission to check the top page’s selection once. It skips private windows, form fields, editable regions, elements marked `data-ufb-private` and selections over 16,384 UTF-16 code units. It never reads the clipboard. Included text is saved as a plain UTF-8 file named `selection.txt`. Check the preview for private details, including anything you masked in the screenshot.

The extension requests access to the active tab. It does not automatically include the page address, page title or browsing history. Those details can still appear in your text or screenshot. Each mask replaces pixels in the saved image. The bundle contains no unmasked original. Earlier downloads and the original webpage stay unchanged.

There is no automatic redaction. If you cannot check or mask the image confidently, leave it out. Save the unencrypted file somewhere you trust.

## Share a screenshot with the docs composer

When the composer requests a screenshot, open **UFB · Save feedback** in the browser toolbar within one minute. Choose **Include** beside the screenshot, mask private details, then choose **Share screenshot with page**. Check the site address and choose **Confirm sharing** or **Cancel**. Check the attachment in the composer before sending. Closing the popup without sharing lets the request expire.

All scripts on the receiving page can read and save the reviewed PNG. The extension shares no selected text, note, subject, video or feedback history. Each image needs a new request and confirmation. The page cannot trigger capture.

In addition to active tab access, the extension requests permission to run a content script on www.brandonbloom.name, localhost and 127.0.0.1. Your browser may ask for permission to read and change data across each host. The manifest filters injection to the hosted /universal-feedback/ path over HTTPS and local HTTP pages on port 8787. The script checks these limits again before responding. Reload the page after enabling access. If the bridge or capture is unavailable, attach an image manually or save a bundle offline.

Composer integrations import `extensionAvailable()` and `requestScreenshot()` from `web/bridge.js`. The first resolves to a boolean within about 300 ms. Treat this as a hint because page scripts can imitate responses. The second resolves to a PNG File or rejects on cancellation, a competing request or timeout. Show toolbar instructions while waiting and keep manual attachment available.
