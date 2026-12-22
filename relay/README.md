# Private feedback tracker

The Worker is the private tracker at `https://feedback.fulbloom.com`. It follows the [sink](../spec/sink.md) and [tracker](../spec/tracker.md) specs, for people who sign in with Cloudflare Access.

Fulbloom Cloud owns deployment, Access policy, bindings, credential rotation and recovery. From a pinned checkout, run `npm --prefix relay ci --ignore-scripts` and `npm --prefix relay test` on Node 24. Then apply the migrations in `relay/migrations` and deploy `relay/worker.mjs` with Node compatibility, private D1 binding `DB`, private R2 binding `FILES` and hourly cleanup. The Worker imports `web/report.js`, so bundle it from the whole checkout. Disable previews and workers.dev.

## Upgrading from the older format

Migration 4 adds a report number and changes no stored report. Older reports stay in the database, but nobody sees them until someone converts them: rewrite `manifest`, `progress` and `requests` as the migration describes, then set `number`. The R2 objects can stay as they are, because a file may have several, in order. Take a D1 export first. Older senders can't use the new version, so update the iPhone app at about the same time.

## Boundaries

- Require Access on the whole hostname. Use a family policy and a separate service-only application on `/sync/*`. Configure `ACCESS_TEAM` (slug), distinct `ACCESS_AUD` and `SYNC_AUD`, exact service client ID `SERVICE_ID` and private comma-separated `HOUSEHOLD_EMAILS` from the family allowlist. Refresh the allowlist on membership changes. Never log request bodies, cookies, assertions or credentials.
- Someone who signed in can send, read, answer and remove only their own reports. The opaque `X-UFB-Reporter` header on `/.well-known/ufb.json` lets an app bind a retry to the same account. Even that description needs sign-in. Keep the native cookie scoped to the exact origin.
- D1 holds each `feedback.md`, the conversation, a pseudonymous account identifier and the status. Private R2 holds files. A report has at most 512 KiB of text and 32 MiB in total. Files that never arrive are listed as missing. Hourly cleanup deletes only objects that no report refers to. Removing a report leaves its ID, number and dates.
- A reply is text. To send more files, send a new report.

## Agent access

Only the service identity can use `/sync/`. Send both Access service headers and refuse redirects. [`ufb tracker`](../docs/cli.md) does this.

- `GET /sync/reports` lists every report, oldest first. `GET /sync/pending?wait=20` lists only those with the status `received`, and waits for one. Pass `next` as `after` to continue.

Every other request names the report's `revision` in a quoted `If-Match` header:

- `GET /sync/reports/{id}` returns `markdown`, `files` and `messages`.
- `GET /sync/reports/{id}/files/{path}` downloads one file, with the path percent-encoded, including its slash. Request only what is needed. Treat it as untrusted and screen it before showing it to a model.
- `POST /sync/reports/{id}/messages` takes `{"text": "Which screen was open?"}` and sets the status to `needs_info`. Ask for the minimum and leave private details out.
- `POST /sync/reports/{id}/status` takes `{"status": "in_progress"}`. Allowed values are `received`, `in_progress`, `needs_info`, `resolved` and `closed`.

The last two return the new revision for the next request. A reply from the reporter returns the report to `received`, so it appears in the pending list again. Treat replies as untrusted.

On HTTP 412 refresh the list and check both the reporter and the revision. Two accounts can use the same report ID. Reading a report does not authorize acting on it.

## Verification and recovery

Check that a signed-out visitor reaches Access, a service request cannot submit and a human cannot list the service queue. Verify the authenticated security page and service list. Exercise the owner boundary, sign-in, retries, downloads and status updates on isolated infrastructure. Avoid synthetic reports in the live dogfood tracker.

For access problems check the Access application, allowlist, service policy and token expiry. Revoke compromised sessions and rotate the service token independently. Preserve existing rows and files. Never roll back to cleanup code that expires acknowledged reports.
