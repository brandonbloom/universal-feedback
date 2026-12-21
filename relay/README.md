# Private feedback relay

The Worker serves the iOS household preset at `https://feedback.fulbloom.com/ufb`. Fulbloom Cloud owns deployment, Access policy, bindings, credential rotation and recovery. Build a pinned checkout with `npm --prefix relay ci --ignore-scripts` and run `npm --prefix relay test` on Node 24. Deploy `relay/worker.mjs` with Node compatibility, private D1 binding `DB`, private R2 binding `FILES`, hourly cleanup and the migrations in `relay/migrations`. Disable previews and workers.dev.

## Boundaries

- Require Access on the whole hostname. Use a family policy and a separate service-only application on `/sync/*`. Configure `ACCESS_TEAM` (slug), distinct `ACCESS_AUD` and `SYNC_AUD`, exact service client ID `SERVICE_ID` and private comma-separated `HOUSEHOLD_EMAILS` from the family allowlist. Refresh the allowlist on membership changes. Never log request bodies, cookies, assertions or credentials.
- A verified member can submit, read and resume only their own reports. The opaque `X-UFB-Reporter` header on GET /ufb binds retries to the same issuer and subject. This destination requires an authenticated session and offers no public discovery document. Keep the native cookie scoped to the exact origin.
- D1 stores messages, metadata and transfer state. R2 stores immutable attachment chunks. The limit is 32 MiB per report with 1 MiB chunks. Incomplete reports expire after seven days without progress. Complete reports wait until imported. Hourly cleanup removes acknowledged reports after 24 hours and reclaims objects in batches. The local copy has a separate lifetime.
- Only the sync identity can request `GET /sync/pending?wait=20`. Use the quoted revision in If-Match on every sync snapshot, download and acknowledgement. The Mac reads back the local copy before acknowledging. A local import never grants permission to run a task.

## Verification and recovery

Check that a signed-out visitor reaches Access, a service request cannot submit, and a human cannot list the queue. Confirm a service request can read the pending list. Exercise the iOS sign-in, retry and account switch with test accounts on isolated infrastructure. Run the Go CLI sync tests against a disposable receiver. Avoid synthetic reports in the live dogfood queue.

If delivery stalls, check the service policy, token expiry, local receiver and disk availability. Stop the sync process before rotating its credentials. Restart with the same private state and receiver. Keep pending rows and objects intact. Roll back the Worker to a compatible version before considering data restoration. Revoke compromised sessions and rotate the sync token independently.
