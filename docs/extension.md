# Browser extension

Open the page you want to comment on. Choose **UFB · Save feedback** from your browser’s extensions menu. The popup works in Chromium browsers and [Safari](safari.html).

<img class="screen" src="screens/popup.png" alt="Extension popup with a local draft and destination lookup">

## Save a report

1. Write a note, choose **Capture visible tab** or do both. If capture fails, you can still save your note. Add an optional title to help you find the report later.
2. Check the screenshot for names, messages and other private details. Drag across the preview to cover an area in black. Repeat as needed. To start over, choose **Remove screenshot** and capture again.
3. Choose **Save bundle**. Check your downloads for `feedback.ufb` before closing the popup. Closing discards your draft. The file includes the title, note and any screenshot you kept.

<img class="screen" src="screens/capture.png" alt="Extension screenshot preview with masking controls">

## Open recent feedback

If you want a local record, select **Keep the last 10 exported notes and titles on this device** before saving. Choose **Open…** and expand an entry to read it. These entries record download requests. Check your downloads for the actual files. From the list or an expanded entry, choose **Back to draft** to write a message or resume editing. Your unfinished title, note and screenshot stay in the popup.

On a shared device, leave history off. The browser can store the text, date and whether you included a screenshot. The screenshot itself stays in the bundle. Turning history off stops new entries. **Clear export history** removes existing entries and leaves downloaded files alone.

## Send a saved report

**Find destination** checks whether the active site accepts feedback. The lookup contacts the site without your note, title, screenshot, page path, query or cookies. You can skip it and save a bundle offline.

To send, open the [web app](web-app.html), choose **Open .ufb** and select the downloaded file. Check the draft and destination, then choose **Send feedback**. Saving in the extension alone never submits a report.

### When giving feedback on the UFB docs

On the [hosted documentation](https://www.brandonbloom.name/universal-feedback/), **Find destination** can offer **Open local sender** after you save. This requires a local copy of Studio running on the same device as the browser. It opens a new tab and closes the popup. Save any edits first. Select the downloaded file in Studio yourself.

To see sent reports, choose **Open…** and **Open local Studio history**. Choose **Restore saved draft and receipts** if you previously chose to remember them. The extension’s export history and Studio’s sent reports are separate.

## What stays private

The extension requests access to the active tab. It does not automatically include the page address, page title or browsing history. Those details can still appear in your text or screenshot. Each mask replaces pixels in the saved image. The bundle contains no unmasked original. Earlier downloads and the original webpage stay unchanged.

There is no automatic redaction. If you cannot check or mask the image confidently, leave it out. Save the unencrypted file somewhere you trust.
