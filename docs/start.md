# Introduction

Universal Feedback Bus (UFB) gives you and your agents one way to report a problem or suggest a change across apps and websites. You choose what to share, where to send it and whether to save it for later.

Say a video freezes every time you turn on captions. Even if the site has no feedback button, you can use the [browser extension](extension.html) to capture the player, cover your account name and add a sentence about what happened. Save the [bundle](bundle.html) and open it in the [web app](web-app.html) to check the contents and [find a destination](discovery.html).

You can also ask your agent to draft a note from your conversation. With the [MCP server](mcp.html), it can show you the wording and destination before you ask it to send. If the destination offers a tracker, you can check back for replies.

## Try it in two minutes

Open [Little List](demo.html), add a task and choose **Create feedback** on the hosted site or **Send feedback** on the local demo. Write a note and add an optional title. Attach a sample file or choose **+ Activity log**. Check everything in the draft and choose **Save bundle** to inspect it offline. If you run the local receiver, you can also send it and open **Sent** to append a note.

The demo is for a trusted local user. Anyone with access to this receiver can read and delete all submissions. Use synthetic data. The static site alone supports offline export.

## Before sending

Check the destination, note, title and attachments together in the draft. An app can suggest a title based on your feedback. You can edit or remove it before sending. The title travels with the report. Choosing **Send** delivers the draft without another confirmation screen.

A video player can offer to include playback position, caption language and a short log. Choose which details to keep. If you change your mind about sharing a screenshot, remove it from the draft.

Developers can [run the demo locally](contribute-web.html), add the [Web SDK](web.html) or use the [report builder](builder.html) for a custom interface.

See [design goals](vision.html) for proposed features and [design review](review.html) for implementation limits.
