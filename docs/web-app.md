# Web app

[Open Bundle studio](app/) to write feedback, open a saved report or send it. You can work offline once the page loads. Reloading requires a connection to the site.

In **To**, enter `owner/repo` or paste a [GitHub repository link](destinations.html#github-issues). UFB recognizes the repository locally. You can save a bundle or change destinations. Creating GitHub issues is unavailable.

<img class="screen" src="screens/studio.png" alt="Bundle Studio with a picture between two paragraphs, a To line and a Send button">

## Write a draft

Write what you noticed. Choose **Add → Attach**, drop files onto the page or paste an image. One picture or video goes into the message at the cursor, and you can keep writing after it. Several at once go into the **Media** gallery below. Everything else goes under **Files**. Dropping a single `.ufb` or report opens it. Use **Attach** to include it as a file instead.

Open a picture’s menu to move it up or down, take it out of the message, comment on it, cover private details or remove it. You can also drag it. Removing a picture keeps the words around it.

Choose **＋ Subject** for a short summary that helps you find the report later. It travels with your feedback.

**Screenshot** asks for permission, takes one frame and stops sharing. If capture fails, choose **Add → Attach** to attach an existing screenshot. Check the names and previews in the draft. Remove anything private. Studio sends whole files, even when a preview shows only the beginning or is unavailable.

Choose **Record screen** and pick a tab, window or display offered by the browser. **Stop recording** adds the silent clip to the draft. **Cancel** discards it. Recording stops after 30 seconds. If the browser does not support recording, attach an existing file.

Open the arrow beside **Send** for two ways to keep your work. Both work without a destination and send nothing.

- **Save Draft** saves the draft and attachments once in this browser. It leaves automatic saving off unless you already enabled it. Only use this on a trusted device.
- **Save a copy** saves the report on your device, to share later. It's a Markdown file you can read anywhere, or a `.ufb` ZIP if there are other files. It isn't encrypted.

## Comment on media

Choose **Annotate…** in the menu of an image or video. Pick a point on an image or pause a video at the moment you want to discuss. For a range, choose **Start range**, move forward and mark the end. Choose **Done** to keep the comments or **Cancel** to leave the draft unchanged. See [Annotations](annotations.html) for how comments travel.

## Choose who gets it

Type anyone's email address in **To**. For a website, type its address and press Return. Studio asks it where feedback goes, without sending your draft, and shows the name, the address and who can read reports. Addresses you used since opening the page appear as suggestions. If the site hasn’t said who can read reports, Studio says so. These are the site’s own claims, and Studio can’t verify them.

A site can [ask for details](web.html#form), such as the steps you took. Every field is optional. Studio fills in your browser if the site asks for it, and shows the value on a collapsed line. Open the line to correct it, or choose **×** to leave it out. If you change the destination, Studio keeps your answers and shows any that the new site didn’t ask for.

For an email address, or a site that only takes email, choose **Write email**. A short message opens in your mail app. With files, Studio downloads `feedback.eml`, a draft for your mail app with the files attached. Check the sending account before you send. If the files are missing, attach them yourself. The recipient gets an ordinary email with your address on it. Clear **Mention UFB** to leave out the one line about how it was made.

To add your name, open the menu beside **Send** and choose **Say who this is from**. Type any name or choose **Anonymous**. Studio can’t sign in to a site that needs to know who is writing.

If you found a security problem, choose **Security problem?** to [report it privately](security.html).

Use sample data with the **Local demo** suggestion because anyone with access to that receiver can read its reports.

## Send feedback

**Send** sends the draft as shown. **Check your draft** asks first in these cases:

- The site marked a detail or file as important and you haven’t decided. You can add it or send without it.
- Your message mentions an attachment that’s missing.
- Anyone will be able to read the report.
- You changed the destination after starting the draft.
- The draft for a site you found holds whole files, details, or text that looks like an email address, credential or long number.

These checks run on your device and can miss private information. **Cancel** keeps your work. **Send anyway** sends it to the displayed recipient. Saving a copy skips the warnings about recipients. **Save Draft** skips every check.

The receiver gets one report with your message, answers and files, in the [format](sink.html) that saved copies use.

Choose the number in **Feedback #1 sent** to open the reference, or find it again in **Open**. The number counts sends in this tab. The confirmation stays open while you read the reference or hover over it. Otherwise it disappears after three seconds with the tab visible. If the reference is shortened, choose **Full reference** in the report details to see the complete value. If the receiver gives no reference, Studio labels it **from your draft**. If delivery fails, send again without edits. The receiver won't store it twice. Editing creates a separate report.

## Open a saved report

Choose **Open a report** or drop a single `.ufb` or Markdown report onto the page. Studio checks the files locally and opens the report read-only, with pictures where the reporter placed them. Only open files from sources you trust. An imported report can include details about the app and the name and version of the app that created it. Sending the original keeps those details.

Choose **Edit as new draft** to change the subject, message or attachments. Clear **Include app details** to leave out the rest. Comments on pictures stay attached to them.

## Find a recent report

Choose **Open** and select **Resume saved draft** to continue writing, or select a sent report in **Recent feedback**. Check the message, destination and attachment details. For the local demo, Studio loads the report and its replies. If the report is unavailable, choose **Retry**. You can return to the draft even while the report loads. Choose **Send note** to follow up. For other destinations, Studio shows a local copy of the details until you reload. It does not check for replies.

For a completed local upload, choose **View image** or **View video** beside a supported attachment. Studio fetches and checks that file only when you ask. Hiding it or leaving the report releases the preview. Studio does not save the file in your receipt history. For a downloaded report, choose **Open a report** to inspect the saved copy.

From either the list or a report, choose **Back to draft** to write feedback. Studio keeps any unfinished subject, message and attachments in place. The cursor returns to the message field. If you opened a saved report, it stays read-only until you choose **Edit as new draft**.

## Keep work on a trusted device

By default, reloading clears unsaved work. A one-time save keeps the last copy until you replace it or choose **Forget saved data**. Later edits stay temporary. **Remember draft & receipts** saves one draft with its files, plus the subjects, dates and references of reports you sent to the local demo. Anyone using this browser profile may see them. Use one tab at a time and download important drafts separately.

Studio remembers the original and selected site origins with the draft. It restores the built-in local demo directly. For a discovered destination, it fills in the site and leaves sending off until you press Return in **To**. Restoring a draft without a saved destination clears the current selection. Restoring never contacts a site.

For automatic saving, wait for **Saved in this browser**. After reloading, choose **Restore with autosave**, or choose **Open** and then **Restore draft and receipts with autosave**. Uncheck **Remember draft & receipts** or choose **Forget saved data** to remove the stored copy. Downloads and reports already sent remain separate.
