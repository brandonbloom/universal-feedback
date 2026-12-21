# Safari extension

The [iOS](ios.html) and [macOS](macos.html) apps can include **UFB · Save feedback** for Safari. Enable it in Safari’s extension settings, then open a webpage and choose the extension from Safari’s menu or toolbar.

<img class="screen" src="screens/popup.png" alt="Shared Safari and Chromium feedback popup">

## Send or save feedback from a page

If the site lists an [email destination](discovery.html#email), check **To** and choose **Save email draft**. Open `feedback.eml` in your mail app. Check the sending account and the attached bundle before sending. If your mail app only displays the file, choose **Save bundle** and attach it to a new message instead.

Select a passage before opening the popup to suggest it as plain text where Safari permits access. Write a note and add an optional subject. Choose **Include** or **Exclude** beside each suggested passage or screenshot. If both appear, use **Include all** or **Exclude all** and adjust either choice individually. You can also choose **Capture visible tab** when available. Drag on an included screenshot to cover private details. This leaves the separate text in `selection.txt` unchanged. Use **Add video** to select a recording. If capture is unavailable or you cannot mask the image, save the note alone.

The screenshot starts selected in memory. Choose **Exclude** to leave it out or **Include** to mask it and allow saving it with the draft. If you leave the default unchanged, **Send checks** requires **Send with screenshot** or **Save with screenshot**. Selected text stays out until you include it.

Opening the popup checks supported HTTPS sites for a destination without sending your draft. Check the recipient address above **Send**. Tap it to view the full URL and delivery method. Organization and destination labels come from the site and are unverified. Review any warnings about sharing evidence. If the page changes or you resume a saved draft, tap the refresh button (**Find destination**) to check again. Retry a failed send without editing to reuse its report ID.

For a local copy, or if Safari blocks delivery, choose **Save bundle**. The popup runs its own checks and any site checks locally. If **Send checks** appears, **Cancel** returns to the draft and **Continue** leaves undecided suggestions out. Check your downloads before leaving the popup. To send the report, open the file in the [web app](web-app.html).

## Keep a draft

On a trusted device, use the arrow beside **Send** to **Save Draft** and close the popup or **Autosave this draft** as you edit. Wait for the saved status before closing. This saves one local copy with the subject, message and included evidence. Use **Open…** to **Resume saved draft** or **Delete draft**. See [draft storage](extension.html) for retention and privacy details.

## Find recent feedback

To keep a local history, tap the arrow beside **Send** and opt in to saving sent and exported notes. Choose **Open…** to read a recent entry. Sent notes show the recipient site. Download requests are labeled separately. Choose **Back to draft** to keep editing. **Clear feedback history** removes those entries from this browser. Downloaded files remain on your device.

Safari keeps this history separate from the native app. The popup cannot read drafts or credentials saved there. Closing the popup discards your unsaved draft. The downloaded file is unencrypted. See the [browser extension guide](extension.html) for screenshot privacy and local history options.
