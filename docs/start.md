# Introduction

Universal Feedback Bus (UFB) gives you and your agents one way to report a problem or suggest a change on any app or website. You choose what to share, where to send it and whether to save it for later.

It is meant to be useful even when the people you’re writing to have never heard of it. Type any email address in the [Mac](macos.html#email) or [iPhone](ios.html#email) app, the [browser extension](extension.html#email) or the [web app](web-app.html), and they get an ordinary email with your words and screenshots.

Say a video freezes when you turn on captions. You have [two ways to report it](model.html#feedback-entry).

- **Embedded feedback.** Choose **Feedback** in the player. It can offer to include the playback position.
- **Standalone feedback.** Open the [browser extension](extension.html) to capture the player and cover your account name. This works even if the player has no feedback button.

To finish later, save a copy and open it in the [web app](web-app.html). You can send it to a website or to anyone's email address, even if they have never heard of UFB.

You can also ask your agent to draft a note from your conversation. With the [MCP server](mcp.html), it can show you the wording and destination before you ask it to send. If the destination offers a tracker, you can check back for replies.

## Give feedback on these docs

Choose **Feedback** in the header or the floating speech bubble as you scroll. Write a note and check the page name and version shown beside **Include app details**. Uncheck it to omit all of those details. Choose **More actions** beside **Send**, then **Save a copy** to download it without sending anything.

Choose **Annotate page** to comment on an element or drag a box around an area. Select a short heading and choose [Track changes](annotations.html#copy-edits) to suggest a rewrite. You can also preview a color or spacing change. Choose **Done** to return to your draft. You can edit or remove comments before you send. [Page annotations](annotations.html#page-annotations) work without a screenshot.

To point out a passage, select it before opening **Feedback**. Check the suggested text and choose **+** to attach it as `selection.txt` or **×** to leave it out. You can change your mind while editing. If you leave it undecided, it stays out. If you mention an attachment you forgot to add, **Check your draft** opens first. Choose **Cancel** to edit or go ahead without it.

Paste an image into the message, drop files onto the draft or choose **Attach**. Check the file list and remove anything you want to leave out. Choose **Screenshot** to pick a screen or window. If the [extension](extension.html) is available, choose **Add tab screenshot**, then open the UFB toolbar popup. Check the preview, mask private details and choose **Share screenshot with page**. Confirm sharing to add it to the draft. You can remove the attachment before sending.

**Send** on the hosted docs and local docs on port 8787 targets the optional UFB collector on this device at `127.0.0.1:57704`. The browser may ask for local network access. Only allow it if you trust the site and run that collector. If the collector is unavailable or access is denied, choose **Save a copy**. The site cannot read your collector’s history.

## Try it in two minutes

Open [Little List](demo.html), the [Web SDK example](web.html#embedding), add a task and choose **Create feedback** on the hosted site or **Send feedback** on the local demo. Write a note and add an optional subject. Attach a sample file or choose **+** beside the suggested **Activity log**. Check everything in the draft and choose **Save a copy** to keep it. If you run the local receiver, you can also send it and open **Sent** to append a note.

The demo is for a trusted local user. Anyone with access to this receiver can read and delete all submissions. Use synthetic data. The static site alone supports offline export.

## Receive feedback

If you make an app or site, you can start small and add more only when you need it. [Tell people where to send feedback](received.html#address) with one small file. [Design goals](vision.html#adoption) describes each step after that.

## Before sending

Check the destination, note, subject and attachments together in the draft. An app can suggest a subject based on your feedback. You can edit or remove it before sending. The subject travels with the report. When there are no warnings, **Send** delivers the draft immediately.

A video player can offer to include playback position, caption language and a short log. Choose which details to keep. If you change your mind about sharing a screenshot, remove it from the draft.

Developers can [run the demo locally](contribute-web.html), add the [Web SDK](web.html) or [build your own composer](web.html#custom).

See [design goals](vision.html) for proposed features and [design review](review.html) for implementation limits.
