# Web app

[Open Bundle studio](app/) to write feedback, inspect a saved bundle or send it to a destination. You can work offline once the page loads. Reloading requires a connection to the site.

<img class="screen" src="screens/studio.png" alt="Bundle Studio with a sample draft and attachment controls">

## Comment on media

Choose **Annotate** on an image or video. Pick a point on an image or pause a video at the moment you want to discuss. For a range, choose **Start range**, move forward and mark the end. Choose **Done** to keep the comments or **Cancel** to leave the draft unchanged. See [Content types](content.html) for other editors and delivery options.

## Write a draft

Write a note, attach files or do both. Choose **Add → Attach**, drop files onto the page or paste an image into the message. Dropping a single `.ufb` opens it for inspection. Use **Attach** to include it as a file instead. Add a short subject if it helps you find the report later. Subjects travel with your feedback. App details are optional.

**Screenshot** asks for permission, takes one frame and stops sharing. If capture fails, choose **Add → Attach** to attach an existing screenshot. Check the names, previews and app details in the draft. Remove anything private. Studio sends whole files, even when a preview shows only the beginning or is unavailable.

Choose **Record screen** and pick a tab, window or display offered by the browser. **Stop recording** adds the silent clip to the draft. **Cancel** discards it. Recording stops after 30 seconds. If the browser does not support recording, attach an existing file.

Before sending or downloading, **Send checks** warns if your message mentions a missing attachment. A site you found with **Find destination** can suggest checks too. Look for the **Destination** label. Studio checks the message and attachment types locally. Changing sites clears those suggestions. Choose **Cancel** to edit or **Continue** to proceed with the draft as shown. **Save Draft** skips these checks.

Open the arrow beside **Send feedback** for two ways to keep your work. Both work without a destination and send nothing.

- **Save Draft** saves the draft and attachments once in this browser. It leaves automatic saving off unless you already enabled it. Only use this on a trusted device.
- **Download bundle** saves an unencrypted `.ufb` file on your device. You can share it later.

## Open a saved bundle

Choose **Open .ufb** or drop a single bundle onto the page. Studio checks the files locally and opens the report read-only. Only open files from sources you trust. An imported report can include the name and version of the app that created it. Sending the original keeps those details. Editing as a new draft removes them.

Choose **Edit as new draft** to change the subject, note or attachments. A subject marked **Generated** keeps that label until you edit it. You can also clear it. Reports with [anchored comments](annotations.html) stay read-only so the comments keep pointing to the right files.

## Send feedback

If the site lists an [email destination](discovery.html#email), check **To** and choose **Save email draft**. Open `feedback.eml` in your mail app. Check the sending account and the attached bundle before sending. If your mail app only displays the file, choose **Save bundle** and attach it to a new message instead.

Enter a site or domain and choose **Find destination**. This contacts the site without sending your draft. Check the address, delivery method and accepted content beside **Send feedback**. If the site requires sign-in, save a bundle instead. Use sample data with **Use local demo** because anyone with access to that receiver can read its reports.

If you change sites after starting a draft, **Send checks** names both recipients. For a destination found through discovery, it also asks before sharing whole files, app or trace details, or text that looks like an email address, credential or long number. These checks run on the device and can miss private information. **Cancel** keeps your work. **Continue** sends it to the displayed recipient. Downloading a bundle skips recipient warnings.

**Send feedback** sends the draft as shown. Choose the number in **Feedback #1 sent** to open the reference, or find it again in **Open**. The number counts sends in this tab. The confirmation stays open while you read the reference or hover over it. Otherwise it disappears after three seconds with the tab visible. If the reference is shortened, choose **Full reference** in the report details to see the complete value. If a form returns no usable reference, Studio labels the reference **from your draft**. The recipient may assign a different reference. If delivery stops partway through, send again without edits to resume where supported. Editing creates a separate report. The receiver may already have part of the original.

## Find a recent report

Choose **Open** and select **Resume saved draft** to continue writing, or select a sent report in **Recent feedback**. Check the message, destination and attachment details. For the local demo, Studio opens the saved receipt and loads that report and its replies. If the report is unavailable or its ID doesn’t match the receipt, choose **Retry**. You can return to the draft even while the report loads. Choose **Send note** to follow up. For other destinations, Studio shows a local copy of the details until you reload. It does not check for replies.

For a completed local upload, choose **View image** or **View video** beside a supported attachment. Studio fetches and checks that file only when you ask. Hiding it or leaving the report releases the preview. Studio does not save the file in your receipt history. For a downloaded bundle, choose **Open .ufb** to inspect the saved copy.

From either the list or a report, choose **Back to draft** to write feedback. Studio keeps any unfinished subject, message and attachments in place. The cursor returns to the message field. If you opened an imported bundle, it stays read-only until you choose **Edit as new draft**.

## Keep work on a trusted device

By default, reloading clears unsaved work. A one-time save keeps the last copy until you replace it or choose **Forget saved data**. Later edits stay temporary. **Remember draft & receipts** saves one draft with its files, plus the subjects, dates and IDs of local demo receipts. Anyone using this browser profile may see them. Use one tab at a time and download important drafts separately.

Studio remembers the original and selected site origins with the draft. It restores the built-in local demo directly. For a discovered destination, it fills in the site and leaves sending off until you choose **Find destination** again. Restoring a draft without a saved destination clears the current selection. Restoring never contacts a site.

For automatic saving, wait for **Saved in this browser**. After reloading, choose **Restore with autosave**, or choose **Open** and then **Restore draft and receipts with autosave**. Uncheck **Remember draft & receipts** or choose **Forget saved data** to remove the stored copy. Downloads and reports already sent remain separate.
