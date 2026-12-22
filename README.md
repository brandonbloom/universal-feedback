# Universal Feedback Bus (UFB)

The name **Universal Feedback Bus** is a nod to USB. The B also stands for **Universal Feedback Bundle**, the portable file you can inspect offline or send to a receiver using the **UFB Protocol**.

UFB is one way to give feedback on any app or website, whether or not its makers have adopted it. The long-term goal is for every product to have a feedback address that people and software can find. You can send ordinary email to any address, or straight to a website that takes reports. See the [design goals](docs/vision.md) and [roadmap](docs/roadmap.md).

This is an unstable, local-first reference implementation for capturing and delivering feedback. A report is [one Markdown file](spec/sink.md), alone or in a ZIP with its files. The [Go MCP server](docs/mcp.md) ships in the CLI.

**Review draft · CalVer 2026.12.20 · SDKs 0.1.0 · all features alpha under [StableVer](https://github.com/brandonbloom/StableVer).** There is no commitment yet to API stability, compatibility or publication.

**Continuing this project?** Start with the [project handoff and next-pass plan](HANDOFF.md), [design goals](docs/vision.md) and [operator adoption plan](ADOPTION.md). The handoff and adoption plan are private. The website and offline handbook include the general vision.

Run `git lfs install --local` and `git lfs pull` before building the site. The guides reuse reviewed SwiftBook and Storybook images.

## Published site

[Read the documentation](https://ufb.brandonbloom.name/) or [browse the HTTP specification](https://ufb.brandonbloom.name/delivery.html#api). GitHub Pages publishes a clean static build on changes to site inputs on main. The hosted demo exports locally. Use a local build for receiver features and generated SDK references.

## Start here

Use Go 1.25.4+, Python 3.12, Graphviz (dot), Make and a modern browser. The [Go CLI](docs/cli.md) builds independently with `make build`. A prebuilt CLI can serve an existing dist directory without Python.

```sh
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements-dev.txt
make serve
```

Open [the local site](http://127.0.0.1:8787/) and try **Demo**. On the Little List page, click Send feedback, review the optional data and try Save a copy or Send. Sent shows all reports in this single-user demo. Use only sample data on a trusted computer. The receiver has no accounts or network authorization. Never expose it to other users.

`ufb serve` keeps each report as a folder in `feedback`. The project is moving to a [simpler format](spec/README.md). The web, Go and Python SDKs, Studio, the browser extension, the CLI and the MCP server use it. The Swift and Android SDKs and the native apps still use the older one with `feedback.yaml`, which `ufb serve` also takes and keeps in inbox.db.

## SDK documentation

Run `npm ci --prefix web --ignore-scripts` and `make references` on macOS with Xcode installed. The site links the generated Swift DocC, Web JSDoc, Python pydoc and Go documentation from the [SDK guides](docs/clients.md). For Android, run the [Dokka build](docs/android.md) before `make references`. Rebuild references after editing SDKs. A basic site build works without the native toolchains and omits links to absent references.

## Review map

- [Brand & theme](https://ufb.brandonbloom.name/branding.html) and [UI principles](docs/ui.md)
- [Start guide](docs/start.md) and [SDK integration](docs/clients.md)
- [Glossary](docs/model.md) and [entity diagram source](docs/model.dot)
- [Spec](spec/README.md): the [report format and sending](spec/sink.md), and [following reports](spec/tracker.md)
- What the SDKs still use while they move to it: [file format](docs/bundle.md) and [HTTP binding](docs/delivery.md)
- [Privacy boundaries](docs/privacy.md) and [prior art](docs/prior.md)
- [Review decisions](docs/review.md) and [private adoption notes](ADOPTION.md)

The static site is built from an explicit set of public sources. Only distribute a clean dist build after review. Keep deployment-specific notes, credentials, SQLite files and real bundles out of the public tree.

## Maintaining contracts

The wire types in ufb/model.py and the routes in ufb/server.py are the editable source. Run make contracts to export OpenAPI and JSON Schema and generate the route constants used by Swift and Python. Client types and transport logic are handwritten. Review the generated diff. The SDKs do not embed a full JSON Schema validator. The receiver validates submissions.

The archive and privacy modules do not depend on HTTP. The Python Store protocol and create factory separate persistence from the web binding. The browser composer loads separately from the sender. The Swift Receiver and Transport interfaces allow custom UI and network adapters. SDK package publication is intentionally disabled.

## Verification

```sh
make test
# For live tests, also install Swift 5.9+ and Chromium
python -m playwright install chromium
make live
```

The live suite starts separate disposable Go and Python receivers on loopback. It exercises the browser, Go CLI, Python sender, MCP stdio client and Swift package against both. Set CHROMIUM to choose the executable. Tests never require the personal deployment. The static site can also be served by any HTTP server, with offline export available on localhost or HTTPS. The standalone receiver serves the generated site and API on the same origin.

## Before release

Follow the [release checklist](docs/review.md#release-checklist), including removal of the documentation site’s local collector settings. Review security, identity, size limits and version negotiation. No credentials, package registry account, vendor service or GitHub remote are needed for local use.

## License

[MIT](LICENSE). It covers the code, spec, docs and artwork. The bundled `web/vendor/js-yaml.js` is also MIT and keeps its own notice.
