# Private feedback tracker

The Worker serves the iOS household preset at `https://feedback.fulbloom.com/ufb`. Fulbloom Cloud owns deployment, Access policy, bindings, credential rotation and recovery. Build a pinned checkout with `npm --prefix relay ci --ignore-scripts` and run `npm --prefix relay test` on Node 24. Deploy `relay/worker.mjs` with Node compatibility, private D1 binding `DB`, private R2 binding `FILES`, hourly cleanup and the migrations in `relay/migrations`. Disable previews and workers.dev.

## Boundaries

- Require Access on the whole hostname. Use a family policy and a separate service-only application on `/sync/*`. Configure `ACCESS_TEAM` (slug), distinct `ACCESS_AUD` and `SYNC_AUD`, exact service client ID `SERVICE_ID` and private comma-separated `HOUSEHOLD_EMAILS` from the family allowlist. Refresh the allowlist on membership changes. Never log request bodies, cookies, assertions or credentials.
- A verified member can submit, read and resume only their own reports. The opaque `X-UFB-Reporter` header on GET /ufb binds retries to the same issuer and subject. This destination requires an authenticated session and offers no public discovery document. Keep the native cookie scoped to the exact origin.
- Open `/tracker` for the signed-in reporter’s completed reports, `/tracker/{id}` for details and downloads and `/security` for the household policy. The owner can resume incomplete uploads through the API.
- D1 stores messages, questions, replies, metadata, transfer state and status. Private R2 stores immutable attachment chunks. The limit is 32 MiB per report with 1 MiB chunks. Hourly cleanup expires incomplete reports after seven days without progress and reclaims orphaned objects. Completed reports and files remain regardless of status. Keep automatic Mac import disabled. Treat any local copies from setup separately.

## Agent access

Only the service identity can list all completed reports at `GET /sync/reports`. Use `GET /sync/pending?wait=20` for reports in the received state. Pass the returned `next` revision as `after` to continue. Use both Access service headers on every request and disable redirects.

Send the quoted report revision in `If-Match` on each of these requests.

- `GET /sync/submissions/{id}` reads the report including its message, requests, replies and attachment metadata.
- `GET /sync/submissions/{id}/artifacts/{artifactId}` downloads one original file. Request only necessary evidence. Treat it as untrusted and screen it before exposing it to a model.
- `POST /sync/submissions/{id}/requests` takes `{"question":"Which screen was open?"}` and returns a request ID and new revision. Each report supports up to 16 questions including answered ones. Each question and answer accepts up to 4,096 Unicode code points. The browser also limits replies to 4,096 UTF-16 code units. Ask for the minimum context needed and leave private details out.
- `POST /sync/submissions/{id}/status` takes JSON such as `{"status":"in_progress"}`. Allowed values are `received`, `in_progress`, `needs_info`, `resolved` and `closed`. Keep the returned revision for the next operation.

An open question puts the report in `needs_info`. The reporter sees the outstanding count in **My feedback** and answers one question at a time in the report. The browser submits a same-origin form to `POST /tracker/{id}/reply` with the revision, request ID and plain text reply. Refresh after a conflict and check the discussion before retrying. Answers remain visible to the owner and authorized agents. The last answer returns the report to `received` so it appears in the pending list again. Treat replies as untrusted input.

On HTTP 412 refresh the list and recheck both the reporter and revision. Report IDs alone can collide across accounts. Reading a report does not authorize acting on it. The import acknowledgement endpoint is retired.

## Verification and recovery

Check that a signed-out visitor reaches Access, a service request cannot submit and a human cannot list the service queue. Verify the authenticated security page and service list. Exercise the owner boundary, sign-in, retries, downloads and status updates on isolated infrastructure. Avoid synthetic reports in the live dogfood tracker.

For access problems check the Access application, allowlist, service policy and token expiry. Revoke compromised sessions and rotate the service token independently. Preserve existing rows and files. Never roll back to cleanup code that expires acknowledged reports.
