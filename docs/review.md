# First design review

Read the [product vision](vision.html) first. The name is settled for this pass. The wire format, SDKs and implementation choices remain open to revision.

## Walkthrough

1. Use the [demo](demo.html) to submit one sentence without picking a category. Try an attachment without text.
2. Add the activity log, remove context and export locally. Inspect the resulting archive with the CLI.
3. Send that file twice. Find one receipt. Append a note in Sent.
4. Compare [the entity model](model.html) with the [HTTP contract](spec/openapi.json). Discuss which features a minimal receiver must have.

## Decisions to challenge

| Current choice | Question for review |
|---|---|
| Universal Feedback and Universal Feedback Bundle share UFB | Check naming and rights before public release. |
| CalVer YYYY.MM.DD, exact match | How should multiple drafts per day and forward-compatible readers work? |
| JSON message in manifest, stored ZIP | Add a Markdown entry point, compression, external content or ReproPack conversion? |
| UUID doubles as retry key | Should receivers issue independent IDs and opaque receipt capabilities? |
| Receipt required by the reference POST | Allow completely write-only receivers with an empty response? |
| One receiver origin with fixed paths | Support subpaths, discovery, version negotiation and federated destinations? |
| Digest and length known up front | How should a recording in progress reserve a slot? Should we adopt tus for transfer? |
| 128 MiB and 16 files | Which limits belong to the protocol, which to a deployment? |
| Optional app and component | When should a suggestion or a template appear? Keep Send available throughout. |
| Notes have IDs but no identity | How should verified replies, authorship, timestamps and visibility work? |
| One shared local inbox | Specify reporter history and operator rights before shared hosting. |
| Full-report excision | Design a narrowly scoped replacement, backup purge and evidence of downstream erasure. |
| Conservative machine view | Which reviewed text and diagnostic fields should an agent be allowed to read? |
| Trace hint only | Define permission-preserving links and paired-device requests, expiry and refusal. |
| Python reference and generated routes | Evaluate full model generation, a Go implementation and a second independent receiver. |
| Static catalog, one monorepo | Decide third-party registration, signing, license terms and package release policy. |

## Adoption scenarios

Start with a media player that already collects playback context. Preserve remote dictation, focus, return to playback, local notes and offline retries. Adapt its receiver before modifying a legacy TV client. Test interrupted uploads on real hardware.

Then try a shared board. Preserve its existing visibility rules for suggestions. Keep community moderation in the board application. Verify private diagnostics never become visible simply because the suggestion is shared.

Finally try external capture with a browser extension and a share sheet. Test a paired device offering an optional diagnostic addendum. Neither device should need to wait for the other to file.

## What the reference pass exercised

| Boundary | Evidence | Still to verify |
|---|---|---|
| Contract | OpenAPI validator, generated-file comparison, example schema checks | Independent second receiver and negotiated draft changes |
| Web and CLI | Chromium exported a ZIP that Python inspected and retried against the same receiver. Multi-chunk delivery and notes worked. | Real screen permission flows, annotation, persistent browser outbox |
| Swift | Foundation transport on Linux sent an artifact, appended a note and read progress | Apple devices, CryptoKit convenience path, native composer and share extension |
| MCP | A stdio client drafted, sent and read a report | Host confirmation enforcement and production access scopes |
| Extension | Popup module saved a bundle with a simulated screenshot | Real toolbar installation and activeTab capture. Automated extension loading was blocked in the test browser. |
| Storage | Concurrent duplicate delivery, restart, hash failure recovery and excision tested | Independent storage adapter, household auth, backups and multi-device policies |

## Implementation lessons

Saving an archive and then pressing Send should preserve the same ID while the draft is unchanged. Otherwise, delivering both copies creates duplicates. The browser now reuses its prepared draft until a field or attachment changes.

Knowing the final digest before sending keeps the first draft simpler but makes the client read the whole file up front. A better solution for long recordings may separate initial declaration from a final signed-off inventory.

The CLI can resume a saved bundle after a process restart. A browser tab has no such guarantee unless the user saved a copy first. Test this distinction before using the draft for large mobile videos.
