# Prior art and lessons

A documented interface can make a client portable even when the service is commercial. Check the behavior that actually crosses the boundary.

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
