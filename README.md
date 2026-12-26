# Universal Feedback Bus (UFB)

> [!WARNING]
> **It's early, and there's nothing to see here yet.** UFB is an experiment being built in the open. Everything will change without notice, including the report format, and nothing is ready to depend on.

The name **Universal Feedback Bus** is a nod to USB. The B also stands for **Universal Feedback Bundle**, the portable file you can inspect offline or send to a receiver using the **UFB Protocol**.

UFB is one way to give feedback on any app or website, whether or not its makers have adopted it. The long-term goal is for every product to have a feedback address that people and software can find. You can send ordinary email to any address, or straight to a website that takes reports. See the [design goals](docs/vision.md) and [roadmap](docs/roadmap.md).

This is an unstable, local-first reference implementation for capturing and delivering feedback. A report is [one Markdown file](spec/sink.md), alone or in a ZIP with its files. The [Go MCP server](docs/mcp.md) ships in the CLI.

**Review draft · CalVer 2026.12.22 · web SDK 0.3.1, other SDKs 0.1.0 · all features alpha under [StableVer](https://github.com/brandonbloom/StableVer).** There is no commitment yet to API stability, compatibility or publication.

**New here?** Start with the [design goals](docs/vision.md) and [roadmap](docs/roadmap.md). To report a vulnerability, see the [security policy](SECURITY.md).

Run `git lfs install --local` and `git lfs pull` before building the site. The guides reuse reviewed SwiftBook and Storybook images.

## Published site

[Read the documentation](https://ufb.brandonbloom.name/) or [browse the HTTP specification](https://ufb.brandonbloom.name/sink.html). GitHub Pages publishes a clean static build on changes to site inputs on main. The hosted demo exports locally. Use a local build for receiver features and generated SDK references.

## Start here

Use Go 1.25.4+, Python 3.12, Graphviz (dot), Make and a modern browser. The [Go CLI](docs/cli.md) builds independently with `make build`. A prebuilt CLI can serve an existing dist directory without Python.

```sh
python3 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements-dev.txt
make serve
```

Open [the local site](http://127.0.0.1:8787/) and try **Demo**. On the Little List page, click Send feedback, review the optional data and try Save a copy or Send. Sent shows all reports in this single-user demo. Use only sample data on a trusted computer. The receiver has no accounts or network authorization. Never expose it to other users.

`ufb serve` keeps each report as a folder in `feedback`.

## SDK documentation

Run `npm ci --prefix web --ignore-scripts` and `make references` on macOS with Xcode installed. The site links the generated Swift DocC, Web JSDoc, Python pydoc and Go documentation from the [SDK guides](docs/clients.md). For Android, run the [Dokka build](docs/android.md) before `make references`. Rebuild references after editing SDKs. A basic site build works without the native toolchains and omits links to absent references.

## Review map

- [Brand & theme](https://ufb.brandonbloom.name/branding.html) and [UI principles](docs/ui.md)
- [Start guide](docs/start.md) and [SDK integration](docs/clients.md)
- [Glossary](docs/model.md) and [entity diagram source](docs/model.dot)
- [Spec](spec/README.md): the [report format and sending](spec/sink.md), [following reports](spec/tracker.md) and [signing in](spec/identity.md)
- [Privacy boundaries](docs/privacy.md) and [prior art](docs/prior.md)
- [Decision log](spec/decisions.md)

The static site is built from an explicit set of public sources. Only distribute a clean dist build after review. Keep deployment-specific notes, credentials and real reports out of the public tree.

## Maintaining contracts

The schemas and examples in [spec/](spec/README.md) are written by hand. `python spec/check.py` checks them against each other, every SDK reads the same examples, and `spec/conformance.py` tests a running receiver. SDK package publication is intentionally disabled.

## Verification

```sh
make test
# For live tests, also install Swift 5.9+ and Chromium
python -m playwright install chromium
make live
```

The live suite starts disposable receivers on loopback. It exercises the browser, the CLI, the MCP server and the Go, Python and Swift SDKs against them. Set CHROMIUM to choose the executable. Tests never require the personal deployment. The static site can also be served by any HTTP server, with offline export available on localhost or HTTPS. The standalone receiver serves the generated site and API on the same origin.

## Before release

- Give the documentation site a public destination. Until then its Feedback button sends to a collector on the reader’s own computer. Remove that address from `site/feedback.js`, `extension/popup.js` and their tests, and leave `-docs-feedback` off.
- Review which sites the extension can reach.
- Check the deployed pages in a clean browser with no collector running. Nothing should contact localhost. Test text, attachments and **Save a copy**.
- Run the full CI workflow on the exact release candidate and verify every job.

No credentials, package registry account or vendor service are needed for local use.

## License

[MIT](LICENSE). It covers the code, spec, docs and artwork. The bundled `web/vendor/js-yaml.js` is also MIT and keeps its own notice.
