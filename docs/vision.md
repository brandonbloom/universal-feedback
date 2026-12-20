# Feedback is a gift

A viewer notices the picture freeze. They press one button on the remote, say “it froze again,” send, and go back to watching. The player knows the playback position. A server may know which request failed. The person on the couch should never have to know either.

That is the experience Universal Feedback aims to make ordinary. This page describes **design goals**. See [what actually works](review.html) before choosing an implementation.

## A small promise

Accept observations anywhere people can make them. A compliment, an idea, a complaint, a screenshot without a caption and an agent's account of a failed task all belong. Make giving feedback cheap enough that someone will do it for a small annoyance. Make adoption inexpensive enough that even a personal project can afford it.

A submission tells someone upstream. A receipt means it arrived. There may never be a response. Keep **delivery**, **optional conversation** and **downstream work** separate. A receiver can feed a high-volume queue. An operator might link five submissions to one bug, split one into three tasks, answer a question or take no action. None of that requires the sender to choose a queue, create an account with a vendor, or open a support case.

## Make the bundle useful by itself

A **Universal Feedback Bundle** is the unit of interchange. A person should be able to save, inspect and hand one to another person offline. An agent should be able to prepare the same artifact, show exactly what would leave the device and wait for authorization. The destination can be decided later. A receiver may expose a write-only inlet. Richer deployments can offer history, progress, replies and additional evidence. The [current HTTP draft](delivery.html) still assumes a receipt and uses reads for resumable uploads. The minimum write-only contract is open.

**Interoperability test.** Give two teams only the specification and fixtures. Can one build a producer for an unfamiliar platform and the other a viewer and receiver? Can a developer switch receivers by changing a destination and still convey the same note, screenshot and diagnostic evidence? Test this before calling the draft portable across vendors.

## How much integration should an app need?

These are adoption choices, not required steps or wire versions. Each should work on its own.

| Level | What the reporter does | What the host provides |
|---|---|---|
| 0 · External | Share an existing photo or video from a phone, capture a tab, or open a standalone app. | Nothing. The reporter chooses what to include and where to send it. |
| 1 · Drop-in | Choose Send feedback from a menu, shortcut or button. | A tiny entry point and a configured destination. Load the composer only when invoked. |
| 2 · Contextual | Report a problem with this card, page or player. | Optional app, component, view, object reference and diagnostic collectors. |
| 3 · Error-aware | Report from an error state or accept a quiet invitation after a crash. | A sanitized exception, request or trace hint. A backend can contribute its own report. |
| 4 · Custom | Dictate from a remote, use a native workflow, script a command or ask an agent. | A custom producer using the same format and delivery contract. No standard UI dependency. |

Expose one coherent developer experience per ecosystem. Keep collectors, composer, packaging, transport and storage independently replaceable. A custom sender should never need to load a UI. A browser cannot reconstruct logs from before the SDK loaded. Use an existing buffer or an optional bounded recorder. Avoid a hidden always-on cost for everyone.

## Send now, enrich later

1. **Preserve the moment.** Capture the pre-dialog view when the platform and permissions permit. Offer file import everywhere possible. Keep unsent work through failures. Never promise background capture a platform cannot provide.
2. **Ask for very little.** Text or evidence suffices. Suggest recent apps, components and relevant metadata using permitted context. Let the reporter correct or ignore the guesses. No mandatory title, category, routing, template or reproduction steps.
3. **Show the sharing decision.** Give a concise inventory and destination, highlight sensitive items, and let the reporter expand, preview, annotate, mask or remove evidence. Review the actual outgoing bytes. If a collector fails, offer to send the rest.
4. **Acknowledge quickly.** A large video can keep uploading after acceptance. Show bytes, percentage, estimated time when meaningful, stalled state and retry. The reporter should be able to leave. Keep a local outbox where the platform supports reliable resumption.
5. **Offer help after acceptance.** “Thanks. Was the player casting?” is a useful optional question. An app can suggest a short template while composing or after Send. A failed lookup or dismissed prompt must never lose a report. Avoid repeated crash prompts.
6. **Let people return.** A standalone Sent view can show saved copies, destinations, receipts and pending transfers even when the receiver has no history service. With permission, attach another note, answer a question or see that a change shipped. Keep the operator inbox separate and simple.

## Evidence over time

Preserve the accepted account of what someone saw. A declared attachment arriving fulfills a promise already in the manifest. Live upload progress belongs to the transfer. A new comment or late diagnostic bundle adds information with its own source and time. Do not silently rewrite earlier evidence.

For a frontend error and a backend exception, keep two sources and link their observations. A matching correlation ID is a clue, never permission to see the other source. Show one timeline only for evidence the viewer may read. A paired device can receive a targeted request for a narrow time window, return an independently authorized contribution, decline or time out. The original report remains useful in every outcome.

Privacy is the deliberate exception to preservation. If a screenshot exposed something private, remove the sensitive original and derivatives, leave only safe replacement pixels and a minimal record that an excision occurred. A history of previous unredacted versions defeats the purpose. [Privacy](privacy.html) distinguishes this goal from today's whole-submission removal.

## Trust depends on the destination

A public beta tester using an unfamiliar site, a guest at a shared television and a developer investigating a crash have different expectations. Keep the standard path simple. A trusted household app may default to rich local diagnostics. A public share action starts with explicit selection. An internal deployment may expose richer tools. Different apps can deliver to one receiver without sharing access rights.

Offer **This time**, **Always** and **Never** for individual sensitive items, scoped to the person, device, data category and destination. Allow choices to be revisited. Central policy controls can come later. Permission to deliver locally does not authorize forwarding to AI. Run deterministic filtering and secret checks before downstream access. Withhold uninspectable evidence by default.

## The website is part of the product

A developer should find a compatible SDK by stack or by capability, see the installation cost and data it touches, and get to a working example quickly. An agent should find the same information in a machine-readable catalog. Publish the vocabulary, [entity model](model.html), examples, contracts, implementation lessons and compatibility evidence alongside the [registry](registry.html). Keep the specification usable independently of the reference runtime, framework, cloud provider or programming language.
