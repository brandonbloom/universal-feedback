# UI principles

People open Feedback in the middle of doing something else. Help them say what happened, see what they’re sharing and get back to work.

## Write for the next action

Before adding an explanation, try removing the decision that needs explaining. Use words people recognize.

| Moment | Example |
| --- | --- |
| Sharing a page name and web app version | **Include page details** |
| A screenshot seems to be missing | **Send without a screenshot?** · **Add Screenshot** · **Send Anyway** |
| Delivery succeeds | **Feedback #45 sent** |
| Retrying could fix a failure | **Couldn’t send** · **Retry** |

If retrying won’t help, say what will. Keep the draft.

<h2 id="tools">Feedback tools</h2>

A tool helps someone express a thought. Keep everyday actions beside the message. Show more specific tools after the person chooses a target. For example, **Annotate page** leads to **Track changes** for a sentence or a comment for a region.

| Intent | Offer when | Inside the tool |
| --- | --- | --- |
| Attach evidence | A file can travel with the draft | Choose a file, drop it or paste an image. Inspect and remove it. |
| Show a screen | A browser or device can capture it | Pick a surface. Offer masking where available. |
| Show a sequence | Recording is available | Stop and keep the clip, or cancel and discard it. |
| Point something out | The person can select a page element or region | Add, edit or remove a comment. |
| [Suggest copy](annotations.html#copy-edits) | A short passage can be shared | Opt in to quoting it, edit the text and review the difference. |

Start with what the host supports, then check the target and the destination. Check capabilities without requesting permissions. If capture is unavailable, keep **Attach** handy. If delivery cannot preserve a tool’s output, offer a bundle or an explicit fallback before sending.

Keep the result in the draft. Opening a tool should never send anything. In embedded feedback the host owns the destination. In a standalone composer, use a compact **To** line. Keep warnings about public sharing or recipient changes visible.

## The draft is the review

Show the destination, message, generated subject and included evidence together. Let people inspect attachments and change their minds. Draw attention to a public destination or a change of recipient.

Keep **Send**, **Save Draft** and **Save Bundle** distinct. Confirm delivery only when the destination accepts the report and its files.

## Let success be quiet

Let the confirmation disappear after three seconds. Selecting **#45** keeps details open. The number counts successful sends locally and can repeat in another tab. Put the full reference in details for support.

A native app can return directly to **Sent**. Never let a timer erase an error or interrupt a new draft.

## Check the same task across clients

Try the embedded form, Studio, browser extensions and Apple apps. Keep the outcome and vocabulary consistent. Use native controls where they fit. Explain intentional differences in the pull request.

Check keyboard access, touch, screen readers, reduced motion and both system appearances. Use synthetic drafts in [SwiftBook](contribute-apple.html) and [Storybook](storybook.html). Show matching light and dark screenshots in the guides.
