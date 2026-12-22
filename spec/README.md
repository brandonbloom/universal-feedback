# The UFB spec

- [Sink spec](sink.md): the bundle, sending it, finding where to send it, and asking for details
- [Tracker spec](tracker.md): following a report, replying, removing it, and saved drafts
- [Decision log](decisions.md): what was decided, why, and what would reopen it. It names people, so it stays off the public site.
- [Report fields](feedback.schema.json), [site description](destination.schema.json), [form](form.schema.json), [annotations](annotations.schema.json), [sink API](openapi.json) and [tracker report](report.schema.json)
- [Examples](examples/cases.json): good and bad reports with the expected result
- [Composer examples](examples/composer.json): how a message splits into text and files, and which form fields show

Every JSON file here is published with the site, along with the sink and tracker specs.

Run `python spec/check.py` to check the schemas and every example. The checker is a small reader written only from the spec.

## Test a sink

`ufb sink` runs the Go sink on this computer. It keeps each report as a folder you can open. `conformance.py` tests any sink with [Hurl](https://hurl.dev) 8.1 or later:

```sh
go run ./cmd/ufb sink -dir "$(mktemp -d)" &
python spec/conformance.py http://127.0.0.1:8788
```

It generates one request per example, then runs the HTTP rules in `hurl/`. `bash ci/sink.sh` does all of this on Linux, including fetching Hurl.

`ufb sink -form form.json` publishes a form, for trying a composer against it. `ufb sink -tracker` also serves the reporter's side of the tracker spec.

## The older format

`2026.12.20/` and `profiles.json` describe what the Swift and Android SDKs, the older parts of the web and Python SDKs, the apps and the other receivers still use. In Go, `legacy/` reads it. `contract.py` generates part of it. Delete each piece once nothing uses it.

Still to write: the tracker's API description, and the generators for SDK types and reference docs.
