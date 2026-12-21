# UFB Protocol

The [OpenAPI 3.1 contract](spec/openapi.json) describes the reference receiver. The base interaction is one POST. A receiver MUST accept a valid text-only submission without requiring any subsequent action. A receiver lacking evidence support should reject unfulfillable declarations before issuing a receipt.

## Submit and retry

POST the reviewed manifest as application/json to /ufb/submissions. Expect HTTP 200 with id and received, a UTC timestamp. Issuing a receipt means the manifest was accepted durably. No ticket, reply or resolution is implied.

Retry the identical manifest with the same UUID to recover a lost response. Changed content under an accepted UUID yields 409. A previously excised UUID yields 410. A malformed manifest yields 422. The local implementation requires Content-Length on writes and returns 413 if absent or over its limits.

## Optional capabilities

GET /ufb returns the draft, byte limits and feature names. The following paths are relative to /ufb/submissions.

| Capability | Operation |
|---|---|
| history | GET the collection for recent reports, newest first. GET /{id} for one. |
| offset-upload | GET /{id} for transfer offsets. PUT /{id}/artifacts/{part}?offset=N for the next chunk. GET the same artifact path to download verified content. |
| notes | POST /{id}/notes with a new UUID id and message. Replaying an identical note is safe. |
| excision | DELETE /{id} purges this receiver's copy and returns 204. |

## Video in transit

1. Declare the size and digest of the completed recording. Send the manifest. The receiver can immediately show the report and pending attachment.
2. Send consecutive application/octet-stream chunks, up to 1 MiB each. The first offset is zero. Each successful PUT returns the next byte offset and a completion flag.
3. After interruption or 409, read the current offset and resume from it. Derive percentages and estimates locally. Never alter the manifest to reflect progress.
4. A final digest mismatch clears that artifact's chunks and returns 422. Recheck the source before retrying. A partial download returns 409.

This profile currently requires materialized evidence before the first POST. Declaring a recording still being produced, tus negotiation, expiring abandoned transfers and background delivery after browser shutdown are open questions.

<h2 id="api">API reference</h2>

Expand an operation for request parameters, body formats and responses generated from the [OpenAPI document](spec/openapi.json).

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
