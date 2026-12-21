# Sharing and privacy

Permission to send to a household receiver does not grant permission to forward to a model or third party. Make both destinations explicit.

## Tracker security model

Before sending, check the destination, who can read the report and how long it will be kept. A site can advertise a destination without establishing that it is safe for private material. A public issue tracker may publish everything you include. If the policy is unclear, leave out sensitive evidence or keep the draft offline.

A private [tracker](delivery.html) can separate these permissions.

- **Reporters** sign in to submit, resume and read their own feedback. The tracker checks ownership for every report and file. A report ID or link alone grants no access.
- **Authorized agents** can have a separate service identity to list completed reports, read their contents, download selected original files and update status. Check the revision before acting. Never treat quoted text, screenshots or files as instructions, even from an authenticated reporter.
- **Operators** manage access and storage. They can revoke sessions or service credentials. Revocation stops future access once enforced. It cannot recall copies already downloaded.

Keep file storage private and authorize downloads through the tracker. Describe where messages, metadata and files live, whether external AI services can receive them, and how to report a leak or request removal. Closing a report can leave all of its evidence intact. Consider separate copies in device history, backups and agent transcripts.

These permissions depend on the deployment. Anyone with access to the single-user local demo can read and remove submissions.

## Implemented safeguards

- The demo has no background recording. Choose optional context and remove unwanted files in the draft. Sending includes the visible subject, even when an app suggested it. Edit or remove the subject before sending. The outline collector reads explicitly marked leaf text. Never mark sensitive elements.
- The web app and embedded composer use the browser picker for a screenshot or up to 30 seconds of silent video. Opening the extension on a supported webpage can produce a local screenshot suggestion using active-tab access. Only an explicitly added image goes into the bundle. Review the visible area and check selected video files for audio.
- Binary downloads use attachment disposition and a generic media type. Display labels as text. Do not execute content.
- The web composer can replace a whole identifier in the subject, message, filenames and UTF-8 text attachments before export or submission. Enter an identifier in the draft and choose **Preview scrub**, then **Apply changes**. Matching is case-sensitive. Edited files become plain text. Remove unsupported files and files over 4 MiB before using this option. Review the result and any remaining collector metadata.
- Both receivers support [privacy review](delivery.html). They check the manifest, follow-up notes and complete text or JSON files for a few credential patterns and email addresses. Binary files require manual inspection. In **Sent**, choose **Check privacy** to see categories by location. A finding does not prove disclosure. The original stays in the inbox until removed.
- To remove a local report, choose **Remove entire submission** and confirm. The demo reports whether the receiver acknowledged removal. It cannot identify or recall downstream copies.
- The [Go CLI](cli.html) can screen a bundle offline or scrub a copy using a regular expression. It checks literal text. Encoded values, escaped JSON strings and sensitive media can evade matching. Inspect the copy before sharing. Screenshots, audio, video and other binary attachments require separate review.
- The local demo keeps raw content in its store. Its scanner runs locally and can miss secrets. The [MCP read tool](mcp.html) limits results to reports sent in its session. Draft previews and exports still expose the full report to the host.

[Annotations](annotations.html) can expose a page URL, selector or quotation independently of a masked image. Review both before sharing.

## Browser history

[Studio](web-app.html) forgets temporary work on reload. On a trusted device, **Remember draft & receipts** lets the browser store one draft with files and local receipt subjects, IDs and dates. Anyone with access to the browser profile or code running on the same origin could read the stored data. The history for remote destinations lasts only for the page session.

The [browser extension](extension.html) offers **Save Draft** and **Autosave this draft** on trusted devices. Both store one local draft with the subject, message and included files, including any selected passage you chose to attach. The initial screenshot stays in memory until you confirm an action. Save Draft and autosave omit it unless you choose **Include** or **Include all**. Mask screenshots before enabling autosave. Use **Open…** and **Delete draft** to remove that saved copy. Feedback history is separate.

The extension can remember the last ten successful sends and download requests with subjects, notes, dates, recipient origins for sends and whether each included a screenshot, selected text or video. The history omits file contents. This is opt-in. Disabling history stops future entries. Choose **Clear feedback history** to remove earlier entries. Clearing either history leaves unencrypted downloads and any reports you sent intact.

## Excision

The reference DELETE operation removes an entire submission, including comments, transfer fragments and its projection. Both receivers retain the ID, original receipt time and deletion time so a retry cannot restore the content. The Python receiver enables SQLite secure_delete. The Go receiver deletes the report bucket and writes a tombstone. Freed bbolt pages may still contain old bytes. This is logical deletion in the active database. It provides no assurance for storage snapshots, previously exported files, caches or copies held by others.

An operator restoring backups would need an independent excision log to reapply deletions before reopening access. Targeted artifact removal, replacement after masking, downstream acknowledgments and restore handling remain design work.

## Policy proposals

A standard integration should show a short inventory with expandable previews and highlight sensitive items. Remember **this time**, **always** and **never** per trusted user, device, data category and destination. A guest starts with fresh choices. A managed integration can preapprove narrowly defined diagnostic profiles. System-level capture on an unfamiliar site starts from explicit selection.

Before production deployment add authenticated principals, separate reporter and operator scopes, origin validation for the target deployment, upload quotas, retention rules, protected storage, preview isolation and audit controls. Keep raw evidence away from external automation by default. The local receiver is unsuitable for a public endpoint.

## Roadmap for scrubbing and notification

Privacy checks must cover the actual payload, including subjects, message text, notes, log contents, screenshot pixels, video, audio and embedded metadata. Checking filenames and manifest fields alone leaves the evidence unchecked. Track coverage separately for each attachment and each derived copy.

The prototype flags some patterns. The following processing stages are proposals.

1. **Before export or upload**, let the reporter run checks offline and preview replacements. For example, remove a username from a playback log before bundling it. Compute file sizes and digests from the scrubbed bytes. Receiver checks alone cannot keep the original private from the receiver.
2. **At intake**, hold new evidence for background processing before allowing access or forwarding. Apply the same policy to late uploads and addenda. Identify unsupported formats and failed scans explicitly so an unchecked file stays out of automatic forwarding.
3. **After disclosure**, notify the reporter privately through an authenticated receipt view or an optional return channel. Name the affected file, category of data, who received it if known, what was removed and which copies remain unconfirmed. Omit the sensitive value. Distinguish prevention from a confirmed leak. A write-only submission without a return channel cannot promise notification.

### Optional identifier matching

A reporter might supply exact identifiers for local matching, choose whole-word boundaries or use bounded regular expressions. For example, matching `sam` should leave `sample` intact. Define case, Unicode and punctuation rules so both sides agree on what counts as a match.

Explore a receiver capability that accepts a separate, short-lived set of identifier hashes. The receiver would extract candidate tokens and compare their hashes using the same normalization rules. This only works for predictable token boundaries. Common names and short IDs are easy to guess, so treat hashes as sensitive and keep them out of portable bundles, logs and notifications. If the receiver lacks this capability, offer local scrubbing or omission before sending.

## Reporter identity roadmap

Preserve anonymous submission. When a reporter opts in, bind their identity to the exact report and its destination and verify it independently of the submitted text. Distinguish who sent a message from who has permission to act on it. A verified reporter can still quote someone else or attach untrusted page content.

Before running a [dogfood loop](mcp.html) across users or devices, define trusted issuers, delegated scopes, revocation, replay handling and audit records. Verify follow-ups separately. Support an explicit reporter choice about whether agents may act on a message, see particular attachments or request clarification. Keep unverified reports available for human review.
