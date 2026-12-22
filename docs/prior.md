# Prior art and lessons

A documented interface can make a client portable even when the service is commercial. Check the behavior that actually crosses the boundary.

**Being discoverable isn’t enough.** [`security.txt`](https://www.rfc-editor.org/rfc/rfc9116) is a close relative of `ufb.json`: a small file at a known address that says where to send one kind of report. In a [January 2025 survey](https://www.uriports.com/blog/security-txt-in-2025/), about 1.25% of the top million domains had one. That is why UFB aims to [work for people who haven’t adopted it](vision.html).

| Reference | What to take from it |
|---|---|
| [ReproPack](https://github.com/yeegz/repropack/blob/main/spec/SPEC.md) | A local ZIP, manifest, hashes and redaction record are useful precedents. Its draft centers on bug reproduction. UFB should also handle informal suggestions and delayed transfer. |
| [Docs Feedback Protocol](https://github.com/fixyourdocs/protocol) | Agents can contribute structured observations about one domain. Its draft is a useful candidate for a future bridge. |
| [Sentry Envelopes](https://develop.sentry.dev/sdk/data-model/envelopes/) and [Bugsink](https://www.bugsink.com/sentry-sdk-compatible/) | Users can redirect compatible error SDKs. Full feedback-widget portability remains unverified. |
| [OpenTelemetry](https://opentelemetry.io/docs/specs/otlp/) | Keep existing log and trace formats. Identifiers can suggest related observations while permissions remain separate. |
| [tus](https://tus.io/protocols/resumable-upload) | Compare the draft offset transfer with a mature resumable upload protocol before freezing it. |
| [IETF email feedback reports](https://www.rfc-editor.org/rfc/rfc5965) and [BagIt](https://www.rfc-editor.org/rfc/rfc8493) | Separate explanatory text, metadata, evidence and integrity rules. |
| [Jam MCP](https://jam.dev/docs/jam-mcp) | MCP opens a tool boundary. Portable evidence still needs its own representation. |
| [Flutter Feedback](https://github.com/ueman/feedback) and [Buglife](https://github.com/Buglife/Buglife-iOS) | Let the app choose invocation and delivery. Preserve visual context before a composer changes the screen. |

## Questions for commercial comparisons

Try the same interrupted video submission, guest session, offline export and receiver switch in Jam, Shake, Luciq, Marker.io and Usersnap. Record whether exported evidence remains meaningful without a service account. These are proposed evaluations. No vendor compatibility or adoption claim follows from the examples above.

## What to reuse and what to study

Evaluate the license of each client, server and service independently. The ability to self-host a server does not by itself establish an open-source license. Compare both cost and independence. Check current licenses before incorporating code.

| Evidence | Design consequence |
|---|---|
| [Sentry JavaScript](https://github.com/getsentry/sentry-javascript) has an MIT SDK. Its [server license](https://github.com/getsentry/sentry/blob/master/LICENSE.md) includes competing-use restrictions during the FSL period. | Study the widget, contextual reporting and envelopes. Keep ingestion independent of a vendor account. |
| [Pulse](https://github.com/kean/Pulse) supports local Apple logging and network inspection. [PLCrashReporter](https://github.com/microsoft/plcrashreporter) captures native crash evidence. | Assess optional providers. Exclude credentials and bodies and check third-party license terms. |
| [html2canvas](https://github.com/niklasvh/html2canvas) reconstructs DOM content. [rrweb](https://github.com/rrweb-io/rrweb) offers replay with masking options. | Distinguish a reconstruction, a true screenshot and an event stream. Prefer small structured breadcrumbs before considering replay. |
| [Buggregator](https://github.com/buggregator/server) accepts diagnostics locally. [Gripe](https://github.com/dested/gripe) packages narrated web observations for agents. | Study local inspection, keyframes, pointer context, transcript editing and irreversible cuts. These are design references, not evidence of broad adoption. |
| [Sentry](https://docs.sentry.io/concepts/otlp/) and [Datadog](https://docs.datadoghq.com/opentelemetry/setup/otlp_ingest/) support OTLP. [W3C Reporting](https://www.w3.org/TR/reporting-1/) describes browser-originated reports. | Use existing evidence formats and error sources wherever useful. Verify whole-submission interchange separately. |
| [BagIt Profiles](https://bagit-profiles.github.io/bagit-profiles-specification/) describe agreement about package contents. [Open311](https://github.com/open311/open311.github.io) demonstrates interoperable civic requests. | Study profile declarations, service discovery and status without imposing a ticket lifecycle. |
| [Apple Feedback Assistant](https://feedbackassistant.apple.com/) provides a public-facing reporting experience. | Study standalone capture, diagnostic requests and follow-up. Keep external capture viable within public OS permissions. |

No broadly adopted vendor-neutral protocol for this entire flow was verified in the initial research. That is a limited finding. Revisit it before standardization. Look for independent implementations exchanging real evidence, not just public repositories.
