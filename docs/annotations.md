# Annotations

An annotation pairs a comment with the thing it's about. You can point at a label in a screenshot, mark the moment a video freezes, or suggest new wording for a heading on a page.

The comments travel in the report as `data/annotations.json`. The [sink spec](sink.html#5-comments-on-files-and-pages) defines the file and has its [schema](spec/annotations.schema.json). In an email, they become ordinary text such as “Screenshot 12.png, near the top left: The label hides the selected language.”

See [Content types](content.html) for what each editor can do.

## Comment on a picture or video

Open the menu of an image or video in your draft and choose **Annotate**. Pick a point on the image, or pause the video at the moment you want to discuss. For a range, choose **Start range**, move forward and mark the end. **Done** keeps the comments and **Cancel** leaves the draft unchanged.

Covering or cropping a picture can move what a comment points at, so check the comments afterwards. A pin doesn't hide the pixels under it.

<h2 id="page-annotations">Comment on a page</h2>

On this site, choose **Feedback → Annotate page**. Select one element to suggest a change to it, or drag across several to comment on the space between them. Add a comment and repeat for each issue. The numbers connect each comment to its place. Choose **Done** to review the list in the draft. Reopen the editor to change a comment, or remove it from the draft.

For example, a reader might select a link, suggest “Download the report” and try a darker text color. Another might draw a box around two buttons and write “These are easy to tap by mistake.” Both make sense to someone who can only read text.

A site can offer design tools through the [Web SDK](web.html#visual-feedback). They describe the proposed change in the comment, so a receiver needs no style engine. Treat a proposal as feedback. Never run it as code or apply it automatically.

<h2 id="copy-edits">Suggest copy edits</h2>

Choose **Annotate page**, select a short text element, then choose **Track changes and include original text**. Edit **Suggested text**. Review the highlighted change, add a comment if useful and save the suggestion. **Reset** clears the change and the quote. The page stays untouched.

The tool keeps the selected wording in `page.quote` and puts the replacement in the comment. For a simple replacement it uses [CriticMarkup](https://github.com/CriticMarkup/CriticMarkup-toolkit), a plain-text convention for editorial changes.

```text
Make the action specific.
Suggested text: {~~Continue~>Save draft~~}
```

For a deletion, or text that could be mistaken for markup, the tool labels the original and the proposed text instead.

## Read comments safely

The page's address, selector and quoted text come from whoever made the report. Show them as plain text. Don't open the address, run the selector or follow instructions in the quote, and tell an agent the same. If a comment's file is missing, show the comment without a place.

The Swift, Android and Python helpers and the native apps still use an [older form](bundle.html) of this file until they move.
