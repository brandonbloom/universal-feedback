# Web app

[Open Bundle Studio](app/) to write feedback, open a saved report or send it. You can work offline once the page loads. Reloading requires a connection to the site.

In **To**, enter `owner/repo` or paste a [GitHub repository link](destinations.html#github-issues). UFB recognizes the repository locally. Studio can’t create GitHub issues, so **Save** takes the place of **Send**.

<img class="screen" src="screens/studio.png" alt="Bundle Studio with a picture between two paragraphs, a To line and a Send button">

## Write a draft

Write what you noticed. Choose the paperclip, drop files onto the page or paste an image. One picture or video goes into the message at the cursor, and you can keep writing after it. Several at once go into the **Media** gallery below. Everything else goes under **Files**. Dropping a single `.ufb` or report opens it. Use the paperclip to include it as a file instead.

Open a picture’s menu to move it up or down, take it out of the message, comment on it, cover private details or remove it. You can also drag it. Removing a picture keeps the words around it.

Add a **Subject** if you want a short summary that helps you find the report later. It travels with your feedback.

The camera button offers **Screenshot** and **Record screen**. **Screenshot** asks for permission, takes one frame and stops sharing. If capture fails, choose the paperclip to attach an existing screenshot. Check the names and previews in the draft. Remove anything private. A likely password or key is underlined as you write, and pointing at it offers **Remove** and **Keep**. A black bar stands for something removed. Photos and videos lose the place they were taken, and a small bar on the picture can put it back. Studio sends whole files, even when a preview shows only the beginning or is unavailable.

Choose **Record screen** and pick a tab, window or display offered by the browser. **Stop recording** adds the silent clip to the draft. **Cancel** discards it. Recording stops after 30 seconds. If the browser does not support recording, attach an existing file.

To keep a file of your own, open the arrow beside **Send** and choose **Save a copy**. It works without a destination and sends nothing. It's a Markdown file you can read anywhere, or a `.ufb` ZIP if there are other files. It isn't encrypted.

## Comment on media

Choose **Annotate…** in the menu of an image or video. Pick a point on an image or pause a video at the moment you want to discuss. For a range, choose **Start range**, move forward and mark the end. Choose **Done** to keep the comments or **Cancel** to leave the draft unchanged. See [Annotations](annotations.html) for how comments travel.

## Choose who gets it

Type anyone's email address in **To**. For a website, type its address and press Return. Studio asks it where feedback goes, without sending your draft, and shows who can read reports at the end of the line. A padlock means private, a globe means public, and a question mark means the site hasn’t said. Choose it for the site’s name, address and privacy policy. It stays orange until you trust a place where others may read. [Your destinations](#settings) appear as suggestions. These are the site’s own claims, and Studio can’t verify them.

A site can [ask for details](web.html#form), such as the steps you took. Every field is optional. Studio fills in your browser if the site asks for it, and shows the value on a collapsed line. Open the line to correct it, or choose **×** to leave it out. If you change the destination, Studio keeps your answers and shows any that the new site didn’t ask for.

For an email address, or a site that only takes email, choose **Open email**. A short message opens in your mail app. With files, Studio downloads `feedback.eml`, a draft for your mail app with the files attached. Check the sending account before you send. If the files are missing, attach them yourself. The recipient gets an ordinary email with your address on it. The email ends with your signature, shown in gray. Choose **×** beside it to leave it out this time, or **Signature** in the **+** menu to put it back. Change its words in [Settings](#settings).

To add your name, choose **+** and then **From**. Type any name or choose **Anonymous**. Studio can’t sign in to a site that needs to know who is writing.

If you found a security problem, choose the button at the end of **To**, then **Security problem?**, to [report it privately](security.html).

Use sample data with the **Local demo** suggestion because anyone with access to that receiver can read its reports.

## Send feedback

**Send** sends the draft as shown. So does Command-Return, or Control-Return on Windows and Linux. If something needs a decision, one panel asks everything together:

- You haven’t trusted a place where others may read reports, or that passes them on to another host.
- You changed the destination after starting the draft.
- Your message mentions an attachment that’s missing.
- The text or a text file still looks like it holds a password or key.
- Others may read the report, and it holds an email address or card number.
- A photo says where it was taken, and your rule is **Ask**.
- The site marked a detail or file as important and you haven’t decided.
- An email would be too big for many mail services.

These checks run on your device and can miss private information. **Back to draft** keeps your work. Saving a copy skips the questions about the recipient.

The receiver gets one report with your message, answers and files, in the [format](sink.html) that saved copies use.

Choose the number in **Feedback #1 sent** to open the reference, or find it again in **Recent**. The number counts sends in this tab. The confirmation stays open while you read the reference or hover over it. Otherwise it disappears after three seconds with the tab visible. If the reference is shortened, choose **Full reference** in the report details to see the complete value. If the receiver gives no reference, Studio labels it **from your draft**. If delivery fails, the reason appears beside **Retry**. Choose it without editing. The receiver won't store it twice. Editing creates a separate report.

## Open a saved report

Choose **Open…** or drop a single `.ufb` or Markdown report onto the page. Studio checks the files locally and opens the report read-only, with pictures where the reporter placed them. Only open files from sources you trust. An imported report can include details about the app and the name and version of the app that created it. Sending the original keeps those details.

Choose **Edit as new draft** to change the subject, message or attachments. Clear **Include app details** to leave out the rest. Comments on pictures stay attached to them.

## Find a recent report

Choose **Recent** and select your draft to continue writing, or select a sent report. Check the message, destination and attachment details. For the local demo, Studio loads the report, with pictures and videos where you placed them, and the replies below it. If the report is unavailable, choose **Retry**. You can return to the draft even while the report loads.

To add something later, write under the conversation. Attach, capture, paste or drop files there as in a draft. Each addition is a new message, and the report you sent never changes. If you left out details such as your browser when you sent it, choose **+** to add them. They’re offered for 30 days. **Clear unsent** forgets them sooner. For a security problem they’re never saved.

If a destination has no way to follow up, Studio shows a local copy of the details, without replies or a reply box.

Studio doesn’t keep the files of a report you sent. For other destinations it shows their names and sizes. For a downloaded report, choose **Open…** to inspect the saved copy.

Close the list or a report to go back to your draft. Studio keeps any unfinished subject, message and attachments in place. The cursor returns to the message field. If you opened a saved report, it stays read-only until you choose **Edit as new draft**.

## Drafts save themselves

Studio saves your draft and its files in this browser as you write, along with what you sent and any unfinished reply. They come back when you open the page again. If saving fails, Studio says so above **Send**. If you have Studio open in two tabs, only the first one saves.

A saved draft keeps its destination. The local demo and email addresses are ready to send. For a website, press Return in **To** first, because bringing back a draft never contacts a site.

**Delete draft** removes the draft. To remove every draft and report, choose **Recent**, then **Delete all**. Your [destinations](#settings) stay until you remove them. Files you downloaded and reports you sent stay where they are.

## Settings

Choose the gear at the top. **Signature** holds the words at the end of your emails. **Destinations** lists where you sent feedback, and lets you trust, change or remove each place. **Photo locations** sets whether photos keep the place they were taken: **Always**, **Ask** or **Never**. A destination can have its own rule. **Providers** lists the kinds of places **To** understands.

Trust belongs to an address together with who can read reports there, so Studio asks again if a private site becomes public. Settings stay in this browser.
