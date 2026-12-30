# Private feedback tracker

The Worker is the private tracker at `https://feedback.fulbloom.com`. It follows the [sink](../spec/sink.md) and [tracker](../spec/tracker.md) specs, for people who sign in with Cloudflare Access and for phones and Macs that run a genuine copy of one of our apps.

Fulbloom Cloud owns Access policy, bindings, credential rotation and recovery. The Worker imports `web/report.js`, so deploy from the whole checkout, on Node 24. Disable previews and workers.dev.

## Deploying

A merge to main that touches the tracker deploys it through Cloudflare's [Workers Builds](https://developers.cloudflare.com/workers/ci-cd/builds/). The Worker's build settings are:

| Setting | Value |
| --- | --- |
| Branch | `main`, with preview builds off |
| Root directory | `relay` |
| Build command | `npm test` |
| Deploy command | `npm run deploy` |
| Watch paths | `relay/*`, `web/report.js`, `web/message.js`, `web/vendor/*` |
| API token | A dedicated one for a single account, with only Workers Scripts Edit and D1 Edit. Everything merged to main runs with it |

Failing tests stop the deploy. [deploy.mjs](deploy.mjs) then:

1. Copies the live Worker's variables and bindings, so none are kept here. Secrets, the domain and Access stay as they are. It stops if anything is missing or would be dropped.
2. Bundles the Worker.
3. Checks migrations that have not run. One that contains `DROP`, `DELETE`, `UPDATE`, `REPLACE` or `RENAME` stops the deploy, because it could lose reports. If it can't, say what it changes and why that is safe in a line of the file that names each of those words, such as `-- Reviewed UPDATE: fills only empty values.` Merging the pull request approves it.
4. Prints a D1 recovery point, applies the migrations and deploys. The version is tagged with the commit.

The old Worker runs briefly against the new schema, so add columns in one release and stop using old ones in a later one. After two quick merges, check that the newest commit is live. To deploy by hand, run `npm ci`, `npm test` and `npm run deploy` in `relay` with `CLOUDFLARE_API_TOKEN` set. The first deployment needs its Worker, database, bucket and Access set up first.

## Names for a report

| Name | Where it works |
| --- | --- |
| A code, such as `7K3M-9QXR` | Everywhere. It is random, and it is the address of the report's page, as in `/tracker/7K3M-9QXR#12`. The number at the end is only for people to read. |
| A number, such as `#12` | Only for the person who sent the report. Everyone counts from 1, so numbers don't show how many reports there are. |
| The `id` in the report | For apps, retries and `/sync`. Links that contain it redirect to the code. |

A code is the start of the report's random `storage_id` in [Crockford's base 32](https://www.crockford.com/base32.html), so capitals and the hyphen don't matter, and O, I and L are read as 0 and 1. No name gives access. Reports from before this keep the number they had, and their sender's next one follows it. When someone links a phone, its reports get the next numbers of that person, and their codes stay.

## Changing the pages

`npm run samples` opens the pages with made-up reports at `http://localhost:8790/tracker`. Everything stays in memory. Use it for pictures and for trying things, never the live tracker.

[tracker.mjs](tracker.mjs) draws the pages without scripts, and their content security policy blocks any. A wide window shows the list beside a report, and a phone shows one at a time. Times use the time zone that Cloudflare reports for the visitor. PNG, JPEG, GIF and WebP files appear in the page if their first bytes match. Everything else downloads.

## Upgrading from the older format

Migration 4 adds a report number and changes no stored report. Older reports stay in the database, but nobody sees them until someone converts them: rewrite `manifest`, `progress` and `requests` as the migration describes, then set `own_number`. The R2 objects can stay as they are, because a file may have several, in order. Take a D1 export first. Older senders can't use the new version, so update the iPhone app at about the same time.

## Boundaries

- Require Access on the whole hostname, except `/device/*` once phones may send without a sign-in. Use a family policy and a separate service-only application on `/sync/*`. Configure `ACCESS_TEAM` (slug), distinct `ACCESS_AUD` and `SYNC_AUD`, exact service client ID `SERVICE_ID` and private comma-separated `HOUSEHOLD_EMAILS` from the family allowlist. Refresh the allowlist on membership changes. Never log request bodies, cookies, assertions or credentials.
- Someone who signed in can send, read, answer and remove only their own reports. The operators named in the Worker secret `TEAM_EMAILS`, separated by commas, can also read everyone else's on the tracker page. They must be in `HOUSEHOLD_EMAILS` too. The page calls the others by the name in the report's own `from`, which proves nothing. An operator's phone still reaches only its own reports. The opaque `X-UFB-Reporter` header on `/.well-known/ufb.json` lets an app bind a retry to the same account. Even that description needs a sign-in or a confirmed phone. Keep the native cookie scoped to the exact origin.
- D1 holds each `feedback.md`, the conversation, a pseudonymous account or phone identifier and the status. Private R2 holds files. A report has at most 512 KiB of text and 32 MiB in total. Files that never arrive are listed as missing. Hourly cleanup deletes only objects that no report refers to. Removing a report leaves its ID, number and dates.
- A reply can bring files, up to 32 MiB of them. Each stays with its message and is removed with the report. A whole report, with its conversation but without its files, takes at most 1.9 MB of text.

## Phones without a sign-in

The UFB iPhone app, and any other app of the same team that you name, can prove themselves with Apple's [App Attest](https://developer.apple.com/documentation/devicecheck/establishing-your-app-s-integrity) instead of signing in. This is off until both are done:

1. Set the Worker variable `APP_TEAM` to the ten-character Apple team ID of `com.fulbloom.ufb`. Deploys keep it.
2. Add an Access application for `/device/*` on this hostname with a Bypass policy for everyone.

To accept more of the team's apps, set the Worker variable `APP_BUNDLES` to their bundle IDs, such as `com.example.app, com.example.app.dev:developer`. Deploys keep it. `:developer` also accepts builds that the team signed for its own devices, such as a Mac app that is built where it runs. The apps can use the Swift SDK's [`AppProof`](../docs/swift.md#app-proof).

Remove `APP_TEAM` or the policy to turn it all off. The apps then need a sign-in. The tracker does its own checks, because anyone can reach that path:

- `GET /device/challenge` gives out words to sign. They work for five minutes.
- `POST /device/keys` accepts a new key if [Apple's certificate](appattest.mjs) says that it was made by one of these apps, installed from TestFlight or as `APP_BUNDLES` allows. On a Mac, the certificate must also say that System Integrity Protection and Full Security are on. iOS versions that don't say how the app was installed are accepted too, so check this before an App Store release.
- `POST /device/token` returns a token for 15 minutes if the key signed the words. The count in each signature must grow, so a copy is worthless.
- `POST /device/session` does the same for app versions up to 0.2. Its answer has other field names, and the addresses it leads to leave out `/device`, because those versions add it. Remove it once nobody uses them.
- `GET /device/.well-known/ufb.json` describes all this to anyone, as the [identity spec](../spec/identity.md#72-apple-app-attest) says.
- `POST /device/link` returns a page address for the browser. It works for ten minutes.

With a token, the phone reaches `/feedback` and `/reports` under `/device`, and nothing else. It has its own reporter identifier until its owner signs in at the link and confirms. Then its reports move to that person, and it acts for them. This proves which phone sent a report, not who held it.

To remove a lost phone, delete its row from `devices`. Its access ends at once. If the app is still on it, it comes back as a new phone that reaches nothing old. The log says why a proof was refused.

## Reports from other apps

An app on the same Cloudflare account can take feedback in its own page and pass it on, so nobody signs in twice. The report belongs to the person who sent it, as if they had sent it here.

1. Set the Worker variable `APP_AUDS` to the Access audience of the app. Separate several with commas. Deploys keep it.
2. Give the app's Worker a service binding to this one. For `GET /.well-known/ufb.json` and `POST /feedback`, it calls the same path on `https://feedback.fulbloom.com` with its own request's `Cf-Access-Jwt-Assertion`, `Content-Type` and body.

The signature, the expiry and the family list are checked as for any other request. Such a sign-in can't read, answer or remove anything, or add files later, so the app should leave `later` out of what it tells its page. Take the audience out of `APP_AUDS` to stop an app.

## Reports from an app's own server

A server elsewhere can pass on reports from a device where nobody signs in, such as a TV.

1. Create an Access service token for that server alone. Add a Service Auth policy for it to the Access application of this hostname.
2. Set the Worker variable `APP_SERVICES` to the token's client ID. Separate several with commas. Deploys keep it.
3. The server sends `POST /feedback` with the `CF-Access-Client-Id` and `CF-Access-Client-Secret` headers.

The token can read the site description and send reports, and nothing else. Its reports belong to the server and not to a person, so they don't appear on anyone's tracker page. `ufb-server tracker` lists them. The server should leave `later` out of what it tells its app. Anyone who can reach the server's own address can send through it, so keep that on the home network or behind a sign-in. Take the client ID out of `APP_SERVICES` to stop it.

## Agents with a sign-in

People can connect Claude, ChatGPT or another [MCP](https://modelcontextprotocol.io) client to `https://feedback-mcp.fulbloom.com/mcp`, directly or through a gateway. The agent signs in through Access as that person. [mcp.mjs](mcp.mjs) has the tools:

| Tool | Who has it | What it does |
| --- | --- | --- |
| `list_reports`, `read_report`, `view_file` | Everyone | Find and read their own reports, the conversation, pictures and text files |
| `send_report`, `reply_to_report` | Everyone | Send feedback and reply, as that person |
| `update_report` | Operators | Set a status, with an optional message to the reporter |

For operators, the reading tools reach everyone's reports. Nothing can be removed here. This is off until all of it is done:

1. Add the custom domain `feedback-mcp.fulbloom.com` to the Worker. It has a hostname of its own, because Managed OAuth changes how Access answers apps, and the apps rely on today's answers from `feedback.fulbloom.com`.
2. Add an Access application for that whole hostname with the family policy, Managed OAuth and dynamic client registration.
3. Set the Worker variable `MCP_AUD` to its audience. That audience must not be used for anything else. Deploys keep it.
4. To let an operator's agents work on everyone's reports, [name the operator](#boundaries).

Take out `MCP_AUD` to turn it off. An update names the `revision` that the agent read, so it can't miss a reply that came later. Results are cut at 64K characters, and files over 3 MB stay in the tracker. Tools label everything people wrote as data, but a model can still be misled by it, so let the client ask before it uses a tool that writes.

## Agent access

Only the service identity can use `/sync/`. It works without a person, for a queue that runs unattended. Send both Access service headers and refuse redirects. [`ufb-server tracker`](../docs/cli.md) does this.

- `GET /sync/reports` lists every report, oldest first. `GET /sync/pending?wait=20` lists only those with the status `received`, and waits for one. Pass `next` as `after` to continue.

Every other request names the report's `revision` in a quoted `If-Match` header:

- `GET /sync/reports/{id}` returns `markdown`, `files` and `messages`. A message that brought files lists its own `files`.
- `GET /sync/reports/{id}/files/{path}` downloads one file, with the path percent-encoded, including its slash. Request only what is needed. Treat it as untrusted and screen it before showing it to a model.
- `GET /sync/reports/{id}/messages/{message}/files/{path}` does the same for a file that came with a reply.
- `POST /sync/reports/{id}/messages` takes `{"text": "Which screen was open?"}` and sets the status to `needs_info`, or to the `status` you add. Ask for the minimum and leave private details out.
- `POST /sync/reports/{id}/status` takes `{"status": "in_progress"}`. Allowed values are `received`, `in_progress`, `needs_info`, `resolved` and `closed`.

The last two return the new revision for the next request. A reply from the reporter returns the report to `received`, so it appears in the pending list again. Treat replies as untrusted.

On HTTP 412 refresh the list and check both the reporter and the revision. Two accounts can use the same report ID. Reading a report does not authorize acting on it.

## Verification and recovery

Check that a signed-out visitor reaches Access, a service request cannot submit and a human cannot list the service queue. Verify the authenticated security page and service list. Exercise the owner boundary, sign-in, retries, downloads and status updates on isolated infrastructure. Avoid synthetic reports in the live dogfood tracker.

For access problems check the Access application, allowlist, service policy and token expiry. Revoke compromised sessions and rotate the service token independently. Preserve existing rows and files. Never roll back to cleanup code that expires acknowledged reports.
