# Changelog

## Unreleased

These changes are in the alpha source builds. An installed app may have a different set of features. See the [roadmap](roadmap.html) for work still under consideration.

<!-- Add user-visible changes at the top of Unreleased. At release, combine related entries into a short summary under the shipped component, version and date. Leave unshipped changes in Unreleased. Keep releases newest first. -->

- The [browser extension](extension.html#browsers) has one guide for every browser, with a compatibility table.
- The [Go SDK](go.html), [CLI](cli.html) and [MCP server](mcp.html) write and send the new [report format](sink.html): one Markdown file, alone or in a ZIP with its files. They no longer read the older bundle. Studio, the apps and the other SDKs move next.
- The [web](web.html#new-format) and [Python](python.html) SDKs can write, read and send the new format with their `report` and `sink` modules.
- `ufb sink -tracker` runs a [receiver](receiver.html) on your own computer where you can follow, answer and remove reports.
- The [browser extension](extension.html) uses the redesigned composer. Write between pictures, answer what the site asks for, and choose **Change** to send to another site. The tab screenshot is now a suggestion that stays out until you add it.
- Choose **Cover details…** in a picture’s menu to black out private parts, in the web composer and the extension. If delivery fails, choose **Edit** to change the report before trying again.
- Sites can publish a form, who can read reports and a privacy link in their [description](discovery.html).
- [Bundle Studio](web-app.html) has the new composer. Write between pictures, check the **To** line, and answer the details a site asks for. The app, component and trace ID fields are gone. Details in a bundle you open are kept.
- In the [web composer](web.html#narrative), write before, between and after pictures. The order is saved in the message. Undecided suggestions are left out without a prompt, unless the app marks one as important.
- Apps can [ask for details](web.html#form) in the web composer, with fields that depend on earlier answers.
- **Subject** replaces **Title**. Update SDK calls, manifest fields and MCP inputs from `title` and `titleSource` to `subject` and `subjectSource`. Use `-subject` with the Go CLI. Upgrade receivers before sending the new fields.
- [Email destinations](discovery.html#email) let Studio and the extension save an email draft with the bundle attached.
- The docs and screenshots follow your system appearance. See the [iOS guide](ios.html) for draft and sent previews.
- The web confirmation closes automatically. Select the feedback number to keep it open and see the reference.
- The embedded [feedback form](web.html) groups the page name and reporting app under **Include page details**. Clear it to leave both out.
- Drop files onto the [feedback form](start.html) to attach them. Review the files in your draft and remove any you want to leave out before sending.
- Search the docs with **⌘K** or **Ctrl+K**. Use the arrow keys to move among results. Queries stay in your browser.
- Start a draft with **Compose Feedback** in Siri or Shortcuts on [Mac](macos.html) and [iOS](ios.html). Review any dictated text before you send.
- [Bundle Studio](web-app.html) shares its writing and attachment controls with the web composer. Click outside the embedded composer to close it. If your draft has unsent changes, you can keep editing.
- Sites can use a [signed-in session](web.html#sender) to associate a report with your account. A developer can opt into local sender recognition on a private test machine.
- In the [Mac app](macos.html), use the arrow beside **Send** or **Retry** to save a draft or export a bundle. You can save even when the destination is unavailable.
- In the [web composer](web.html), choose **Annotate page** to comment on an element or drag over an area. On sites that enable design suggestions, preview changes to text, color and spacing. You can edit or remove each suggestion before sending.
- The [browser extension](extension.html) gives the message more room. When the site supplies an organization and destination name, you can check them alongside the delivery address.
- Use Command-Tab to return to an open feedback window on the Mac. Choose **New Feedback with Screenshot…** in the menu bar to start a separate draft with the display under the pointer.
- On Mac, review a suggested screenshot in the draft. Choose **Exclude** to leave it out. If you leave the default selection unchanged, the app asks before sharing it.
- The [iOS app](ios.html) saves a recovery copy while you edit. If you cancel with unsaved changes, you can keep editing, save the draft or discard the changes.
- The [iOS app](ios.html) shows a count of unanswered questions for supported reports. Open the report and follow the link to answer in the tracker.
