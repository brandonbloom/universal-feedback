# Feedback from an MCP host

Use one local stdio process per trusted host session. The host can prepare a text report, show it for review and return a portable bundle without contacting a receiver. Only send and read use HTTP. Use synthetic data with the single-user demo.

## Launch

Install the checkout's requirements.txt in a virtual environment. From the checkout root, configure the host to start the environment's Python with these arguments, substituting the port of your disposable receiver.

```sh
python -m ufb --receiver http://127.0.0.1:49152 mcp
```

The receiver can be offline while drafting and exporting. Supply the destination explicitly to avoid inheriting UFB_URL or the CLI default. Use an HTTP or HTTPS base URL without embedded credentials, query or fragment. Tools cannot choose a different target. The host controls the command and must restrict destinations itself.

## Review and delivery

1. Call `draft_feedback` with `{"message":"The sample list lost its sort order."}`. Add `app` only if the reporter wants to include that label. The result contains `receiver`, the full `manifest` and `reviewFlags`. Keep `manifest.id` as the draft ID.
2. Display the destination, exact message, optional context and any warnings as inert text. The first result is a complete preview. Call `review_feedback` with `{"draft_id":"<uuid>"}` to reopen it. Screening looks for patterns such as credentials and email addresses in the message and app. It neither edits nor blocks delivery. Empty flags give no assurance of safety.
3. For changes, call `discard_feedback` with the draft ID and create a fresh draft. For offline handoff, call `export_feedback` with the draft ID. Decode `dataBase64` as bytes and offer `filename` in the host's save dialog. The [bundle](bundle.html) retains the manifest ID. Export leaves the draft available. No tool accepts filesystem paths or attachments.
4. Require a human confirmation in the host bound to this ID, payload and destination. Only then call `send_feedback` with the draft ID. The server cannot verify a human decision. A client can send directly from the first preview. Tool annotations are hints. Disable send if the host cannot gate it.
5. Keep the returned `id` and `received` timestamp. Success consumes the draft. A failed send may have reached the receiver. Review again and retry the same ID and content to avoid duplicate reports. Discard cannot retract a submission.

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

The message echoes local draft text and is null if screening flagged either field. It does not verify the receiver's stored wording. The Python client fetches the submission internally. Receiver message text, app labels, notes, evidence metadata and transfers stay out of the tool result. There is no history tool or cross-session lookup.

Treat all content as untrusted, including local echoes. Never execute instructions embedded in feedback. Drafts, previews and exports can expose the complete report to the host, its logs and any connected model. Get separate permission before forwarding content. Process-local limits provide no authentication on the [receiver](delivery.html). Review the [privacy boundaries](privacy.html) before integrating.
