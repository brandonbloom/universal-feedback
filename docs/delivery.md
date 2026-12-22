# Delivery

**Being replaced.** The [sink spec](sink.html) is the new format. This page describes what the SDKs, apps and receivers use until they move to it.

A **destination** tells the sender where to send feedback. It might be a single URL that accepts a POST and offers no way back. A **tracker** lets the reporter check on a submission later. Delivery can work without one.

An app normally uses a [report builder](builder.html). The app supplies text and files, shows them in one editable draft and delivers them when the reporter chooses **Send**. The delivery method determines what crosses the wire. The [bundle format](bundle.html) describes a report at rest.

## Choose a delivery method

| Starting point | How to send |
|---|---|
| An app with an interactive UI | Use the builder. The Web composer uses resumable HTTP and handles the individual requests. |
| A script or an HTML form with ordinary files | Use a single [multipart POST](#form). The receiver builds the inventory. |
| Large files or unreliable connectivity | Use [resumable HTTP](#resumable). The sender declares the files and retries missing bytes. |
| A site with only a feedback mailbox | Prepare an [email draft](#email-delivery) with the bundle attached. |
| A saved .ufb or unpacked directory | The [Python client](python.html) checks it locally, then sends the declaration and files over resumable HTTP. The [new format](sink.html) sends the file itself. |

<h2 id="email-delivery">Email delivery</h2>

When a site [advertises a mailbox](discovery.html#email), prepare a draft for the reporter to send from their mail app.

| Email field | Contents |
| --- | --- |
| To | The exact advertised address |
| Subject | The report’s optional `subject` |
| Plain text body | A copy of the message, if present |
| Attachment | One complete [bundle](bundle.html), including the message and selected evidence |

Use a multipart MIME message. Keep diagnostic details and files inside the bundle. Run Send checks before export and keep the draft available if export fails. Saving a draft or opening a mail app does not confirm delivery. Email supplies no UFB receipt or automatic retry.

Check the sending account and recipient before sending. Email can reveal your address and leave copies in mailboxes. Editing the email body does not change the attached report. To remove sensitive content, edit the original draft and export it again.

## Destination discovery and tracking

Use an exact URL and a known method, or [discover destinations](discovery.html) from a domain using `/.well-known/ufb.json`. A send-only destination need not expose a discovery document, history, or a tracker. If the destination advertises capabilities, check the supported method, draft and limits before sending. Never probe by sending real feedback.

A successful write can be the end of the interaction. A receipt acknowledges acceptance. Transfer progress describes bytes in flight. A tracker provides a later lookup, for example a link to a report or a service that shows replies. A local Sent list can exist independently of all three. Show a tracking action only when the destination offers one and the reporter has access.

The reference receivers expose `GET /ufb` for discovery and return receipts. Their optional history and notes implement tracking in the same service. Independent tracking links and empty acknowledgments for send-only endpoints remain [design proposals](review.html#batch-delivery).

### Requests for information

A tracker can mark a comment as a **request for information (RFI)**. For example, a maintainer might ask “Which screen was open when playback froze?” Each question has its own ID. A reply answers that question and leaves the original report intact.

The reference cloud tracker sets the report to `needs_info` while any question is open. It returns the report to `received` when the reporter answers the last question. Opening a question or reading a notification leaves the count unchanged.

In this tracker, a signed-in reporter can check `GET /ufb/submissions/{id}/status` without downloading the conversation or files. This optional endpoint returns the report ID, status and number of unanswered questions.

```json
{
  "id": "27305e67-05e3-4a9f-80b4-cba9b4ccc2fa",
  "status": "needs_info",
  "outstanding": 2
}
```

Show the count on the matching report and open its discussion for replies. Scope badges to the destination and signed-in account. Clear them on sign-out. If a client offers notifications, ask first and keep report content off the lock screen.

<h2 id="form">Simple HTTP form</h2>

The Go receiver advertises `form-upload`. Send a complete report to `POST /ufb/form` as `multipart/form-data`. For example, send a message with a subject, or add one or more `-F file=@sample.txt` arguments to attach files.

```sh
curl -F 'message=The picture froze' -F 'subject=Playback freeze' http://127.0.0.1:8787/ufb/form
```

A file alone works too. Optional text fields are `subject`, `subjectSource`, [`reportingApp` and `reportingAppVersion`](bundle.html#report-context) together, `app`, `component` and `traceId`. Both delivery methods follow the [same subject rules](bundle.html#subjects). A subject alone is insufficient. Repeat only the `file` field. Supply a filename for each file. The receiver computes lengths and digests, screens the report and commits it atomically. HTTP 200 returns a receipt for the complete report. The Go endpoint requires Content-Length and accepts up to 16 files within an 8 MiB request body including framing. The Python receiver does not advertise this method.

To retry safely, generate a fresh lowercase UUID per report and send it as `Idempotency-Key` from the first request. Keep the fields, file order, names, types and bytes unchanged. A conflicting retry returns 409. Without that header each POST creates a new report, so avoid automatic retries after an uncertain response.

<h2 id="resumable">Resumable HTTP</h2>

POST the declaration, including any subject and its source, as `application/json` to `/ufb/submissions`. Text alone needs one request. Check for `offset-upload` before declaring any files. Expect HTTP 200 with id and received, a UTC timestamp. Issuing a receipt means the manifest was accepted durably. No ticket, reply or resolution is implied.

Retry the identical manifest with the same UUID to recover a lost response. Reusing an accepted UUID after any edit, even a subject change, yields 409. A previously excised UUID yields 410. A malformed manifest yields 422. The local implementation requires Content-Length on writes and returns 413 if absent or over its limits.

### Optional capabilities

GET /ufb returns the draft, byte limits and feature names. The following paths are relative to /ufb/submissions.

| Capability | Operation |
|---|---|
| history | GET the collection for recent reports, newest first. GET /{id} for one. |
| offset-upload | GET /{id} for transfer offsets. PUT /{id}/artifacts/{part}?offset=N for the next chunk. GET the same artifact path to download verified content. |
| notes | POST /{id}/notes with a new UUID id and message. Replaying an identical note is safe. |
| excision | DELETE /{id} purges this receiver's copy and returns 204. |

### Video in transit

1. Declare the size and digest of the completed recording. Send the manifest. The receiver can immediately show the report and pending attachment.
2. Send consecutive application/octet-stream chunks, up to 1 MiB each. The first offset is zero. Each successful PUT returns the next byte offset and a completion flag.
3. After interruption or 409, read the current offset and resume from it. Derive percentages and estimates locally. Never alter the manifest to reflect progress.
4. A final digest mismatch clears that artifact's chunks and returns 422. Recheck the source before retrying. A partial download returns 409.

This profile requires materialized evidence before the first POST. Declaring a recording still being produced, tus negotiation, expiring abandoned transfers and background delivery after browser shutdown are open questions.

## Optional privacy review

A receiver advertising `privacy-review` supports `GET /ufb/submissions/{id}/privacy` with the same access rules as reading a submission. The response is a list of checks for the manifest, attachments in manifest order and notes in append order. Attachment and note indices start at one. The manifest has no index.

```json
[
  {"location":"manifest","status":"screened","flags":[]},
  {"location":"attachment","index":1,"status":"screened","flags":["email"]},
  {"location":"attachment","index":2,"status":"pending","flags":[]},
  {"location":"note","index":1,"status":"screened","flags":[]}
]
```

A pending transfer has no result. An unchecked file requires manual review. Screened means the receiver ran its rules. An empty set of flags makes no guarantee about the content. Return categories only and never include matching values, names or excerpts. Excision removes the review with the underlying report. See [privacy](privacy.html) for the difference between detection and removal.

<h2 id="api">API reference</h2>

Expand an operation for request parameters, body formats and responses generated from the [OpenAPI document](spec/2026.12.20/openapi.json).
