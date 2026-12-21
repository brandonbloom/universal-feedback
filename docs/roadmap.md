# Roadmap

The first goal is to make it clear where a report goes and who can act on it. These priorities can change as people try the alpha. See the [changelog](changelog.html) for features you can try.

## Sender identity

**Connect a signed-in sender to a tracker.** The [Web SDK](web.html#sender) can use a site session. The next step is to show which identity the receiver verified and let the reporter choose whether an agent may act. On a single-user test machine, a developer can opt into local sender recognition. That shortcut cannot verify a person on a shared machine. A name in a report cannot establish identity or grant an agent permission to act. See [reporter identity](privacy.html).

## Next decisions

1. **Make delivery predictable.** A site that only accepts messages should work without a tracker. If a connection drops after a send, retrying should produce one report. Test that behavior with [forms and resumable uploads](review.html#batch-delivery).
2. **Show who can see the report.** A trusted team might publish feedback as a public issue. Show the audience and privacy policy before sending, and let the reporter leave private logs out. See [trust and audience](vision.html#trust-and-audience).
3. **Catch sensitive details.** Check attachments as well as the message. If a receiver removes a secret, tell the reporter which file was affected and what was removed without repeating the secret. See the [privacy plan](privacy.html).

## Markdown bundles

Use [feedback.md](bundle.html#markdown) as the main manifest for standalone reports. The Go tools can pack a note for existing ZIP readers. Add the same reader to the web, Apple, Python and Android SDKs before switching ZIP and directory writers to `feedback.md`. Test both roots independently and reject archives with both manifests. Keep delivery independent of the on-disk encoding.

## Later

- Invite another device to [add evidence](review.html#batch-capture) to an existing report. Keep the original intact and let the other person decline.
- Check that independent apps and receivers can exchange bundles before opening the [registry](registry.html) to third parties.

Before public distribution, the documentation site needs a public destination or offline export alone. The [release checklist](review.html#release-checklist) covers removing the local test route and checking delivery from a clean browser.
