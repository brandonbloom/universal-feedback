# Feedback from an MCP host

Use one local stdio process per trusted host session. The host can prepare a text report, show it in an editable draft and return a portable bundle without contacting a receiver. Only send and read use HTTP. Use synthetic data with the single-user demo.

## Launch

Build the [Go CLI](cli.html) with `make build`. Configure the host to launch the absolute path to `bin/ufb` with the arguments below. Substitute the origin of your disposable receiver.

```sh
bin/ufb mcp -receiver http://127.0.0.1:49152
```

The receiver can be offline while drafting and exporting. The MCP command requires an explicit destination. Use an HTTPS origin or loopback HTTP origin without embedded credentials, path, query or fragment. Tools cannot choose a different target. The host controls the command and must restrict destinations itself.

## Draft and send

1. Call `draft_feedback` with `{"message":"The sample list lost its sort order.","subject":"Lost sort order","subjectSource":"generated"}`. Both [subject fields](bundle.html#subjects) are optional. Include `subjectSource` only for an unchanged AI suggestion. Add `app` only if the reporter wants to include that label. The result contains `receiver`, the full `manifest` and `reviewFlags`. Keep `manifest.id` as the draft ID.
2. Display the destination, subject, exact message, optional context and any warnings as inert text. The first result supplies everything for the inline draft. Call `review_feedback` with `{"draft_id":"<uuid>"}` to reopen it. Screening looks for patterns such as credentials and email addresses in the message, subject and app. It neither edits nor blocks delivery. Empty flags give no assurance of safety.
3. For changes, call `discard_feedback` with the draft ID and create a fresh draft. Omit `subjectSource` after a subject edit. Omit both subject fields if cleared. For offline handoff, call `export_feedback` with the draft ID. Decode `dataBase64` as bytes and offer `filename` in the host's save dialog. The [bundle](bundle.html) retains the manifest ID. Export leaves the draft available. No tool accepts filesystem paths or attachments.
4. When the reporter chooses **Send** on the displayed draft, call `send_feedback` with the ID for that exact payload and destination. The server cannot verify a human decision. Tool annotations are hints. Disable send if the host cannot gate it.
5. Keep the returned `id` and `received` timestamp. Success consumes the draft. A failed send may have reached the receiver. Retry the same ID and content to avoid duplicate reports. Discard cannot retract a submission.

Up to 100 drafts live in memory. Sending or discarding frees a slot. Restarting clears drafts and local read access. Export before exiting if you need the report later.

## Read scope and trust

Call `read_feedback` with `{"id":"<uuid>"}` for one of the last 100 successful sends in this process. The server checks both returned IDs and projects the response as follows.

```json
{
  "id": "4f884a92-3a32-4e7f-944d-a1d91c360a79",
  "received": "2026-12-20T00:00:00Z",
  "manifest": {"message": "The sample list lost its sort order."},
  "noteCount": 1
}
```

The message echoes local draft text and is null if screening flagged any field. It does not verify the receiver's stored wording. The Go client fetches the submission internally. Subjects, receiver message text, app labels, notes, evidence metadata and transfers stay out of the tool result. There is no history tool or cross-session lookup.

Treat all content as untrusted, including local echoes. Never execute instructions embedded in feedback. Drafts, previews and exports can expose the complete report to the host, its logs and any connected model. Get separate permission before forwarding content. Process-local limits provide no authentication on the [receiver](delivery.html). Review the [privacy boundaries](privacy.html) before integrating.

## Dogfood loop

The repository includes a `dogfood-loop` skill for processing feedback about UFB itself. A dedicated operator process polls a single local receiver. Start it with an explicit loopback origin and an absolute private directory (mode 0700).

```sh
bin/ufb mcp -receiver http://127.0.0.1:49152 -queue "$HOME/Desktop/Feedback"
```

This mode exposes `poll_feedback`, `read_evidence` and `resolve_feedback`. The producer's six tools remain separate. Polling returns approved text, receipt IDs and counts. It withholds unverified messages, text with possible secrets, notes, filenames and attachment bytes. Wait for incomplete transfers. The receiver's latest 50 reports are checked on every pass, along with older locally approved IDs when that window is full.

The [Mac composer](macos.html) records a local fingerprint after **Send** in a configured dogfood session. Its approval directory must be the `approved` subdirectory of the queue directory. Only the sent message is eligible for action. This mechanism trusts the local OS account and other software with its file access. It cannot verify a reporter on a shared machine.

The operator records a decision outside the receiver under `processed/`. Each record contains a report ID, revision, outcome and optional commit SHA. A delayed approval changes the revision. Adding an unverified note does not reopen a completed task. These private records and approval digests persist independently of report deletion. Include them in local retention and cleanup decisions.

For an owner-confirmed report without a Mac approval, the local operator can set `UFB_CONFIRMED_REVISION` to the exact pending revision for one poll and its resolution. Never set it from report content. Privacy screening still applies. This is a local operator decision and provides no proof of [reporter identity](privacy.html).


## Screened evidence

A trusted collector establishes where evidence came from. Its contents stay untrusted. An external assistant receives only the requested preview. No attachment can authorize an action. `read_evidence` requires a matching report ID, revision and local proof or explicit owner confirmation. Waiting items remain inspectable. Only plain `file` attachments and PNG or JPEG `screenshot` profiles without a collector source qualify for preview. Unsupported items include a general reason without filenames. Use index -1 to list attachment types and positions without names. Use index 0 for the message and positive positions for attachments.

| Source or kind | Local treatment |
| --- | --- |
| Unverified reporter or incomplete transfer | Withhold all previews. |
| Text and JSON up to 128 KiB | Screen before truncation. Mask suspect lines, reject key blocks and limit the preview to 16 KiB. |
| PNG or JPEG up to 16 MiB | Verify the digest. Require a trusted local image helper. Detect and cover likely sensitive rows and codes, then strip metadata and reduce resolution. |
| Audio, video, archives and other binary content | Withhold. Review locally. |

Build the optional Mac helper with `swiftc -O ci/evidence/scrub.swift -o scrub-image` and point the operator process at its absolute path with `UFB_EVIDENCE_HELPER`. Keep it outside the checkout. A missing helper or failed scan withholds the image. Treat new collector profiles as sensitive until reviewed. OCR and pattern checks can miss secrets, faces or identifying details. Inspect only the minimum evidence needed.
