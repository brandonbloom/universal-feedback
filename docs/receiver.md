# Go receiver

`ufb sink` receives reports on your own computer. It follows the [sink spec](sink.html) and keeps each report as a folder you can open without any software.

```sh
bin/ufb sink -tracker -dir "$(mktemp -d)" -name "Little List" -audience private
```

It listens on `http://127.0.0.1:8788`. Send it something with the [CLI](cli.html), or with nothing but curl.

```sh
curl -H 'Content-Type: text/markdown' -d 'Captions stop after the ad.' http://127.0.0.1:8788/feedback
```

| Flag | Effect |
| --- | --- |
| `-tracker` | Lets people on this computer follow, answer and remove reports, as in the [tracker spec](tracker.html). Open [the list](http://127.0.0.1:8788/) in a browser. |
| `-form FILE` | Asks for the details in a [form](sink.html), such as `spec/examples` shows. |
| `-name`, `-audience` | Tell reporters who receives their report and who can read it. |
| `-max-bytes N` | Limits one request, 32 MiB by default. Files over the limit follow the message. |
| `-any-origin` | Lets web pages on every site send reports. They still can't read any. |

A report's folder holds `report/` as it was sent, `receipt.json` and `replies/`. The receipt holds upload addresses, so keep the folder private and out of any website. Removing a report deletes its contents and replies. The ID stays, so sending it again gets 410.

There are no accounts. With `-tracker`, everyone on this computer counts as the reporter of everything. The list and the reports refuse other computers and scripts from other sites. Don't put this receiver behind a proxy. For a site with accounts, use the `sink` package as an example and check who is asking.

<h2 id="older">Receiver with the site and Studio</h2>

`ufb serve` is `ufb sink -tracker` with this site, Studio and the demo in front of it. It takes the current format at `/feedback` and keeps each report as a folder in `-dir`. It also still takes the [older format](delivery.html) at `/ufb`, which the native apps use until they move. The older reports go to the database. It is for one trusted user on loopback.

### Run a disposable inbox

With the Go toolchain installed, run this from the repository root. Choose an unused local port and keep the printed directory private.

```sh
inbox=$(mktemp -d)
echo "$inbox"
go run ./cmd/ufb serve -site '' -dir "$inbox/feedback" -db "$inbox/inbox.db" -port 18787
```

Use synthetic data. Read the site description at `http://127.0.0.1:18787/.well-known/ufb.json`. Stop the process before copying the database or opening it with another receiver. Restart with the same path to resume.

The server checks the connecting peer, Host, Origin and browser fetch metadata. Serve any trusted browser UI from the same origin. Keep databases, backups and bundles outside the static site. Do not proxy this service or bind it to a shared network. Local processes can read, change and delete every report. There are no accounts or per-reporter views.

### Opt in to docs dogfooding

For a private test, use the disposable directory above and start a separate receiver on the required address, `127.0.0.1:57704`.

```sh
go run ./cmd/ufb serve -site '' -db "$inbox/docs.db" -port 57704 -docs-feedback
```

This trusts **every page and script** on each of these origins to submit reports and files, including unrelated pages and any process serving the local preview port.

- `https://www.brandonbloom.name`
- `http://127.0.0.1:8787`
- `http://localhost:8787`

The docs form and the browser extension POST a report to `http://127.0.0.1:57704/feedback`, exactly as the [sink spec](sink.html) says. The browser may request local network permission. This lets the listed origins send. It doesn't let them read any reports.

Stop the receiver or restart without `-docs-feedback` to disable access. Leave it off for releases.

### Recover delivery in the older format

- Retry a form POST only if the first request included an Idempotency-Key.
- Retry a lost resumable POST with the original declaration and UUID. An identical retry returns the original receipt even when the inbox is full. Changed content returns 409. Notes have their own retry IDs.
- After interruption or a 409 on PUT, fetch the submission and resume at the stored offset. Only one concurrent write can advance a given offset. A missing upload tail or failed final digest resets that artifact to zero and returns 422. Check the source before retrying.
- A partial download returns 409. The receiver verifies complete downloads before sending bytes and buffers at most two concurrent artifact downloads. A failed verification returns 500. Preserve the source bundle until you have checked delivery.
- DELETE takes no body. It removes the report, notes, partial and complete files, privacy results and history entry in one transaction. The receipt and deletion time remain. Retries return 410. Already started reads can finish. Freed pages, backups and exported copies may retain data. Restoring an older snapshot can undo excision.

### Storage for the older format

The Go implementation reserves 256 KiB per active report plus all declared evidence against a 4 GiB logical budget. A new declaration that would exceed it returns 507 without a receipt. Excision releases the reservation. There is no automatic eviction or expiry. This budget does not reserve disk space. Allow extra room for bbolt pages, indexes, tombstones and transaction overhead. The database file can stay large after deletion.

Each report accepts up to 256 notes with a combined JSON array size of 128 KiB as encoded by Go. New notes beyond either limit return 413. Older notes remain readable and retryable. The receiver coalesces small writes into 32 KiB blocks. HTTP chunks can still be as large as 1 MiB.

History reads the newest 50 active reports by default. Use `?limit=1` through `?limit=100`. On first open of a legacy inbox, the receiver builds the history index and reservations atomically from report metadata. It skips tombstones and preserves over-budget reports. Inconsistent report metadata can prevent opening. Keep a private backup before upgrading and avoid writing the upgraded database with older binaries.

### Review late evidence in the older format

GET `/ufb/submissions/{id}/privacy` returns the manifest check followed by attachment and note checks in declaration or append order. Positions start at one within each list. The response omits filenames, matched values and raw messages.

| Status | Meaning |
| --- | --- |
| pending | The declared file has not passed final verification. |
| screened | The text rules ran. An empty flags list cannot establish safety. |
| unchecked | The file needs manual review because the scanner cannot interpret it. |

The receiver screens completed evidence in the upload transaction. Review checks the manifest and notes and reuses file results keyed by artifact ID, digest and screening version. Missing or outdated results trigger verification and screening on first review, which can delay other writes. Failure returns 500 without committing partial results. Cached checks describe intake and do not attest to present file integrity.

Inspect binary media and encoded content separately. Review does not redact data, restrict raw access, notify anyone or authorize forwarding. Obtain separate consent before sharing with another destination.

### Single-user browser development

Only on a private development machine, opt into treating local browser messages as the operator's own feedback. Use a private, existing `approved` directory in the same queue that the MCP operator reads. Leave this option off on shared machines.

```sh
ufb serve -port 57704 -docs-feedback -db "$queue/inbox.db" \
  -local-sender-dir "$queue/approved"
```

The receiver checks the socket, Host, exact Origin and browser fetch metadata. It records a private digest of the receipt and declaration only at creation. Local docs at `http://localhost:8787` and `http://127.0.0.1:8787` and Studio at `http://127.0.0.1:57704` can send. Hosted docs, missing browser headers and retries of earlier reports cannot acquire this status. To stop trusting new reports, omit the flag and restart.

A local process can imitate a browser. Scripts on either local origin also share that trust. Use only trusted development pages. The assumption covers the screened message after uploads finish. Attachments and replies remain untrusted. See the [Web SDK](web.html#sender) for signed-in sites.
