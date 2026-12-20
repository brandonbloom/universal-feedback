# Universal Feedback (UFB)

UFB stands for both **Universal Feedback**, the ecosystem, and **Universal Feedback Bundle**, the portable unit of interchange. The UFB Delivery Protocol defines how to send a bundle to a receiver.

An unstable, local-first reference implementation for capturing and delivering feedback. A submission can consist of one sentence, one file, or a note with evidence. A receiver can acknowledge a manifest before all its evidence arrives.

**Review draft · CalVer 2026.12.20 · SDKs 0.1.0 · all features alpha under [StableVer](https://github.com/brandonbloom/StableVer).** No API stability, compatibility, publication or licensing commitment has been made.

**Continuing this project?** Start with the [project handoff and next-pass plan](HANDOFF.md), [product vision](docs/vision.md) and [operator adoption plan](ADOPTION.md). The handoff and adoption plan are private. The website and offline handbook include the general vision.

## Start here

Python 3.12, Graphviz (dot), and a modern browser are needed for the demo build. With the prebuilt dist directory, install requirements.txt and run the serve command directly.

```sh
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements-dev.txt
make serve
```

Open [the local site](http://127.0.0.1:8787/) and try **Demo**. On the Little List page, click Send feedback, review the optional data and try Save bundle or Send. Sent shows all reports in this single-user demo. Use only sample data on a trusted computer. The receiver has no accounts or network authorization. Never expose it to other users.

## Review map

- [Start guide](docs/start.md) and [SDK integration](docs/clients.md)
- [Glossary](docs/model.md) and [entity diagram source](docs/model.dot)
- [File format](docs/bundle.md) and [JSON Schema](spec/manifest.schema.json)
- [HTTP binding](docs/delivery.md) and [OpenAPI](spec/openapi.json)
- [Privacy boundaries](docs/privacy.md) and [prior art](docs/prior.md)
- [Review decisions](docs/review.md) and [private adoption notes](ADOPTION.md)

The static site is built from an explicit set of public sources. Only distribute a clean dist build after review. Keep deployment-specific notes, credentials, SQLite files and real bundles out of the public tree.

## Maintaining contracts

The wire types in ufb/model.py and the routes in ufb/server.py are the editable source. Run make contracts to export OpenAPI and JSON Schema and generate the route constants used by Swift, Python and JavaScript. Client types and transport logic are handwritten. Review the generated diff. The SDKs do not embed a full JSON Schema validator. The receiver validates submissions.

The archive and privacy modules do not depend on HTTP. The Store protocol and create factory separate persistence from the web binding. The browser composer loads separately from the sender. The Swift Receiver and Transport interfaces allow custom UI and network adapters. SDK package publication is intentionally disabled.

## Verification

```sh
make test
# For live tests, also install Swift 5.9+ and Chromium
python -m playwright install chromium
make live
```

The live suite starts a disposable loopback server and database and exercises the browser, Python sender, MCP stdio client and Swift package. Set CHROMIUM to choose the executable. Tests never require the personal deployment. The static site can also be served by any HTTP server, with offline export available on localhost or HTTPS. The standalone receiver serves the generated site and API on the same origin.

## Before release

Review licensing, security, identity, size limits, version negotiation and the assumptions listed in docs/review.md. No credentials, package registry account, vendor service or GitHub remote are needed for local use.
