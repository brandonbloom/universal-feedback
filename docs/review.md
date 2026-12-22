# Design review

Start with the four delivery decisions. They determine what every SDK can expect from a receiver. See the [design goals](vision.html) for context.

## Review order

Review one batch at a time. Accept the defaults together or flag individual rows by number. Each batch names the milestone it blocks. The recommendations below are proposals. The [HTTP contract](delivery.html) describes what works in the prototype.

| Review in order | Needed before |
|---|---|
| [1. Delivery and compatibility](#batch-delivery) (1–4) | Another team builds a receiver |
| [2. Access and privacy](#batch-access) (5–8) | Multiple people share access |
| [3. Capture and addenda](#batch-capture) (9–11) | Devices collaborate on a report |
| [4. Distribution](#batch-distribution) (12–13) | Third parties publish integrations |

## Already decided

- **Name.** Universal Feedback Bus is the ecosystem. A Universal Feedback Bundle is the portable file. Both use UFB.
- **Version.** Use one CalVer draft per day (`YYYY.MM.DD`). Changes accumulate under that date. Intermediate builds are unstable and can be incompatible within the day. Pin a commit to reproduce an exact build.
- **Archive.** Start with [feedback.md](bundle.html#markdown) for a standalone note. Pack it into a ZIP with a shallow `feedback.yaml` at the root for existing clients. Store collector output in files. JSON Schema describes the decoded data model. Interactive senders use a [builder](builder.html) independently of this storage format.

<h2 id="batch-delivery">1. Delivery and compatibility</h2>

| Decision | Recommended default | Why |
|---|---|---|
| 1. What counts as sent? | Accept an empty success response for a complete write to a send-only destination. Show pending files separately for staged transfers. | A simple form can finish in one request. A reporter can tell whether a video is still uploading. |
| 2. How do apps find a destination? | Allow an exact address and known method. For a domain, look up [site metadata](discovery.html). Keep trackers optional and authorize them separately. | A webhook can receive feedback without storing it or serving reads. |
| 3. Who builds the report? | Let the [builder](builder.html) send fields and files directly. Use forms for small reports and resumable delivery for finished large files. Explore remote drafts for live recording. | The simplest client can skip archive creation, hashing and inventory management. Remote drafts need expiry and cancellation. |
| 4. Where do limits belong? | Specify limits per method. Test small forms, interrupted transfers and offline archives separately. Preserve unknown collector profiles in formats that support them. | A limit on one HTTP request need not restrict an offline report. |

### Retry policy to revisit before shared hosting

If a TV loses its connection just after sending, a retry should leave one report. Use a random report ID for retryable sends. Preserve it on export. At the same destination, silently accept the same report under that ID. Reject changed content under that ID and keep deleted IDs retired. Two independently created reports with the same words remain separate.

Give the receiver its own internal record ID. Return the same generic acknowledgment for a first or repeat write-only send. Require separate proof of access to recover a receipt, resume uploads or read history. A copy of the file alone gives no such permission. This avoids a persistent device identifier. The tradeoff is that a guest who loses the proof cannot recover progress from the file alone. Conflict responses can still reveal that an ID was used. Review that risk with batch 2.

<h3 id="identifiers">Which number should people see?</h3>

**Proposal.** Send a report to two trackers. The sender needs one key to retry the same report. Each tracker can give it a different reference, such as **Tasks #45** and **Player #218**. A person asking for help can quote the reference from the relevant tracker.

| Who chooses it | Purpose | Where it belongs |
| --- | --- | --- |
| Sender | A random ID per report keeps retries safe without identifying the person or device. | Saved bundle and delivery request |
| Receiver | An internal key keeps storage under the receiver’s control. | Receiver only |
| Tracker | A short reference identifies the conversation within that tracker. | Receipt, history and support links |

For a send-only destination, **Sent** is enough. Keep any local history number local. Never treat a reference as permission to read a report.

One open question is whether a hand-written Markdown note can omit the ID. Generating it on first pack keeps the source short, but packing the same file twice would create separate reports unless the sender saves the key. For now, the manifest requires the UUID.

The local prototype returns the original receipt for an identical keyed retry. The simple form requires an explicit retry key for this behavior. The demo has one trusted user and no access controls.

<h2 id="batch-access">2. Access and privacy</h2>

For decisions 5 and 7, test the [trust and audience proposal](vision.html#trust-and-audience) with a trusted project that publishes GitHub issues. Can a reporter tell what will be public and keep a diagnostic log private?

| Decision | Recommended default | Why |
|---|---|---|
| 5. Who can see a report? | Guests may submit. Limit history to the reporter and authorized operators. Check read, upload, reply and deletion permissions separately. Review OAuth registration and scopes before supporting sign-in. | A shared device should not expose another person's reports. |
| 6. Who sent a report or reply? | Verify [reporter identity](privacy.html) independently per message. Keep guests anonymous and require separate permission for agent actions. Keep replies within the report audience. | An anonymous submission can stay anonymous. |
| 7. What can be forwarded? | Review metadata and payloads offline, recheck on receipt and give automation only explicitly approved fields. Flag unchecked media. Notify the reporter privately of the affected file, category and action without repeating the value. | A missed secret can be addressed without copying it into a notification. |
| 8. What does removal cover? | Start with whole-report deletion. Reapply deletions on restore and distinguish local removal from confirmed downstream removal. Defer selective replacement. | Hiding a field leaves copies in files, backups and older layers. |

<h2 id="batch-capture">3. Capture and addenda</h2>

| Decision | Recommended default | Why |
|---|---|---|
| 9. Must people categorize feedback? | Keep app, component and templates optional. Offer suggestions after the first input. | A single sentence or attachment is enough. |
| 10. Can another device add evidence? | Require a one-use, expiring invitation with explicit acceptance. Allow refusal. Keep trace IDs as hints only. | The first submission can finish even if the second device is offline. |
| 11. How should addenda combine? | Keep independent bundles, order them explicitly, reject path conflicts and check access per layer. Pilot playback reports before a shared board. | Local inspection can validate the design before adding wire features. |

<h2 id="batch-distribution">4. Distribution</h2>

| Decision | Recommended default | Why |
|---|---|---|
| 12. Who can list a component? | Keep the registry first-party until there is a publisher verification process, signed metadata and a shared conformance suite. | A listing should make ownership and compatibility clear. |
| 13. When do packages ship? | Keep using source builds until licensing, package names and release ownership are reviewed. Version SDKs independently of daily drafts. | A protocol edit need not force every package to ship. |

## Destination roadmap

Use the [documentation trial](discovery.html) to test local delivery from the browser. Before inviting public reports, choose an HTTPS receiver, define who can read reports and publish retention and deletion rules. Decide whether sites sharing a domain need project-scoped discovery. Keep loopback delivery limited to explicit local testing.

<h2 id="release-checklist">Release checklist</h2>

- Replace the documentation site's loopback destination with a verified HTTPS destination or remove the advertisement. Remove the matching client exception and update discovery tests and examples.
- Remove the direct loopback form target from the docs composer and its local content security policy exception. Disable `-docs-feedback` in any distributed launch configuration. Review extension site access before publishing.
- Check the deployed pages and description from a clean browser without the collector. Confirm that discovery and delivery never contact localhost. Test text, attachments and offline export.
- Run the full CI workflow on the exact release candidate and verify every job before publishing.

## Proposal for layered bundles

The [Go CLI](cli.html) can overlay an addendum on the original for local inspection. Both inputs are ordinary [bundles](bundle.html). A viewer could open a playback report and a later server log together while each archive remains independently inspectable. Completing an upload already declared in the original manifest would add no layer.

The experiment keeps each manifest under a distinct layer path and rejects conflicting IDs. No addendum relationship is sent over HTTP. Hiding a file in a later layer leaves the original bytes intact. Excision must remove those bytes from the underlying layers.

## Walkthrough

1. Use the [demo](demo.html) to submit one sentence without picking a category. Try an attachment without text.
2. Add the activity log, remove context and export locally. Inspect the resulting archive with the CLI.
3. Send that file twice. Find one receipt. Append a note in Sent.
4. Compare [the entity model](model.html) with the [HTTP contract](spec/2026.12.20/openapi.json). Discuss which features a minimal receiver must have.

## Adoption scenarios

Start with a media player that already collects playback context. Preserve remote dictation, focus, return to playback, local notes and offline retries. Adapt its receiver before modifying a legacy TV client. Test interrupted uploads on real hardware.

Then try a shared board. Preserve its existing visibility rules for suggestions. Keep community moderation in the board application. Verify private diagnostics never become visible simply because the suggestion is shared.

Finally try external capture with a browser extension and a share sheet. Test a paired device offering an optional diagnostic addendum. Neither device should need to wait for the other to file.

## What the reference pass exercised

| Boundary | Evidence | Still to verify |
|---|---|---|
| Contract | OpenAPI validator, generated-file comparison, example schema checks | Negotiated draft changes and independent implementations outside this repository |
| Web and CLI | Chromium exported a ZIP that Go and Python verified and retried against both receivers. Multi-chunk delivery and notes worked. | Real screen permission flows, annotation, persistent browser outbox |
| Swift | Foundation transport on macOS and Linux sent an artifact, appended a note and read progress | Physical iOS devices and share extension |
| MCP | A stdio client drafted, sent and read a report | Host confirmation enforcement and production access scopes |
| Extension | Popup module saved a bundle with a simulated screenshot | Real toolbar installation and activeTab capture. Automated extension loading was blocked in the test browser. |
| Storage | Concurrent duplicate delivery, restart, hash failure recovery and excision tested | Household auth, backups and multi-device policies |

## Implementation lessons

Saving an archive and then pressing Send should preserve the same ID while the draft is unchanged. Otherwise, delivering both copies creates duplicates. The browser now reuses its prepared draft until a field or attachment changes.

Knowing the final digest before sending keeps the first draft simpler but makes the client read the whole file up front. A better solution for long recordings may separate initial declaration from a final signed-off inventory.

The CLI can resume a saved bundle after a process restart. A browser tab has no such guarantee unless the user saved a copy first. Test this distinction before using the draft for large mobile videos.
