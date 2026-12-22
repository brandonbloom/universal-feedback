# Design goals

These goals extend beyond the prototype. See the [design review](review.html) for tested behavior and open questions.

For app behavior and wording, see [UI principles](ui.html).

## Keep submission simple

Accept a single image, a suggestion or an automated error report without requiring a category. A receiver can route several reports to one bug, split one into several tasks or take no action. Reporters should be able to submit without an account in the team's issue tracker.

## Make the bundle useful by itself

A **Universal Feedback Bundle** stores a report at rest. Interactive apps can [send directly](web.html#custom). A person should be able to save, inspect and hand one to another person offline. An MCP client should be able to prepare the same artifact, show exactly what would leave the device and wait for authorization. The destination can be decided later. A destination may only accept writes. A tracker can provide follow-up separately. Richer deployments can offer history, progress, replies and additional evidence. The [current HTTP draft](delivery.html) still assumes a receipt and uses reads for resumable uploads. The minimum write-only contract is open.

**Interoperability test.** Give two teams only the specification and fixtures. Can one build a producer for an unfamiliar platform and the other a viewer and receiver? Can a developer switch receivers by changing a destination and still convey the same note, screenshot and diagnostic evidence? Test this before calling the draft portable across vendors.

## How much integration should an app need?

A [standalone composer](model.html#feedback-entry) works without product integration. Embedding a composer lets the product offer context such as playback position. Each should work on its own.

| Level | What the reporter does | What the host provides |
|---|---|---|
| 0 · Standalone | Share an existing photo or video from a phone, capture a tab, or open a standalone app. | Nothing. The reporter chooses what to include and where to send it. |
| 1 · Embedded | Choose Send feedback from a menu, shortcut or button. | A tiny entry point and a configured destination. Load the composer only when invoked. |
| 2 · Contextual | Report a problem with this card, page or player. | Optional app, component, view, object reference and diagnostic collectors. |
| 3 · Error-aware | Report from an error state or accept a quiet invitation after a crash. | A sanitized exception, request or trace hint. A backend can contribute its own report. |
| 4 · Custom | Dictate from a remote, use a native workflow, script a command or use an MCP client. | A custom producer using the same format and delivery contract. No standard UI dependency. |

Expose one coherent developer experience per ecosystem. Keep collectors, composer, packaging, transport and storage independently replaceable. A custom sender should never need to load a UI. A browser cannot reconstruct logs from before the SDK loaded. Use an existing buffer or an optional bounded recorder. Avoid a hidden always-on cost for everyone.

## Send now, enrich later

1. **Preserve the moment.** Capture the pre-dialog view when the platform and permissions permit. Offer file import everywhere possible. Keep unsent work through failures. Never promise background capture a platform cannot provide.
2. **Ask for very little.** Text or evidence suffices. Suggest recent apps, components and relevant metadata using permitted context. Let the reporter correct or ignore the guesses. No mandatory subject, category, routing, template or reproduction steps.
3. **Show the sharing decision.** Give a concise inventory and destination, highlight sensitive items, and let the reporter expand, preview, annotate, mask or remove evidence. Review the actual outgoing bytes. If a collector fails, offer to send the rest.
4. **Acknowledge quickly.** A large video can keep uploading after acceptance. Show bytes, percentage, estimated time when meaningful, stalled state and retry. The reporter should be able to leave. Keep a local outbox where the platform supports reliable resumption.
5. **Offer help after acceptance.** “Thanks. Was the player casting?” is a useful optional question. An app can suggest a short template while composing or after Send. A failed lookup or dismissed prompt must never lose a report. Avoid repeated crash prompts.
6. **Let people return.** A standalone Sent view can show saved copies, destinations, receipts and pending transfers even when the receiver has no history service. With permission, attach another note, answer a question or see that a change shipped. Keep any operator tools separate.

## Evidence over time

Preserve the accepted account of what someone saw. A declared attachment arriving fulfills a promise already in the manifest. Live upload progress belongs to the transfer. A new comment or late diagnostic bundle adds information with its own source and time. Do not silently rewrite earlier evidence.

For a frontend error and a backend exception, keep two sources and link their observations. A matching correlation ID is a clue, never permission to see the other source. Show one timeline only for evidence the viewer may read. A paired device can receive a targeted request for a narrow time window, return an independently authorized contribution, decline or time out. The original report remains useful in every outcome.

Privacy is the deliberate exception to preservation. If a screenshot exposed something private, remove the sensitive original and derivatives, leave only safe replacement pixels and a minimal record that an excision occurred. A history of previous unredacted versions defeats the purpose. [Privacy](privacy.html) distinguishes this goal from today's whole-submission removal.

<h2 id="trust-and-audience">Who will see my feedback?</h2>

**Proposal.** A developer you trust might turn every submission into a public GitHub issue. You might happily share a bug description there and still want to keep a crash log on your device. A [site description](sink.html#3-finding-a-destination) can say whether reports are public or private. It does not yet say how they will be used.

Show two independent facts beside **Send**.

- **Trust** reflects the reporter’s own choice. Keep a local trust store scoped to the person, device and exact destination. Let people inspect or revoke saved choices. A site cannot grant itself trust through discovery.
- **Audience** describes who the destination says can see each part of the report, including forwarded copies. **Public** means anyone can read it. **Private** names a restricted audience, such as the support team. **Unknown** means the audience is unclear or undisclosed. A sign-in requirement tells you nothing about publication.

Show the intended use in the draft with short labels such as **Public · Creates a GitHub issue**, **Private · Support team only** or **Shared with an AI service**. Name downstream recipients, show which fields and files they receive and link to the destination’s privacy policy. These are claims by the destination. The client cannot guarantee what happens after delivery.

Keep private diagnostics out of public or unknown routes, even for trusted destinations. If a destination offers a separate private route, let the reporter choose it for the log and preview exactly what goes into the public issue. Otherwise, keep the log local and offer to send just the description. Withhold unchecked evidence from automatic forwarding and run [privacy checks](privacy.html) before sharing.

Offer **This time**, **Always** and **Never** for individual data categories. Ask again if the audience, use or forwarding destination changes. Permission to send to a local receiver alone never authorizes forwarding to an AI service.

## The website is part of the product

A developer should find a compatible SDK by stack or by capability, see the installation cost and data it touches, and get to a working example quickly. Software should find the same information in a machine-readable catalog. Publish the vocabulary, [entity model](model.html), examples, contracts, implementation lessons and compatibility evidence alongside the [registry](registry.html). Keep the specification usable independently of the reference runtime, framework, cloud provider or programming language.
