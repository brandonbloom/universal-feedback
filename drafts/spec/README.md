# Draft: the next UFB spec

A draft for review. It replaces nothing yet: the working spec is still in `spec/`. Only the draft Go receiver in `sink/` uses these files. They live here because the site publishes every JSON file under `spec/`.

- [Sink spec](sink.md): the bundle, sending it, and finding where to send it, and asking for details
- [Tracker spec](tracker.md): following a report, replying, removing it, and saved drafts
- [Decisions](decisions.md): what was decided, why, and what would reopen it
- [Report fields](feedback.schema.json), [site description](destination.schema.json), [form](form.schema.json), [sink API](openapi.json) and [tracker report](report.schema.json)
- [Examples](examples/cases.json): good and bad reports with the expected result
- [Composer examples](examples/composer.json): how a message splits into text and files, and which form fields show

Run `python drafts/spec/check.py` to check the schemas and every example. The checker is a small reader written only from the spec.

`UFB_DRAFTS=1 make site` adds the drafts to the docs site for review. The published site leaves them out.

## Test a sink

`ufb sink` runs the Go sink on this computer. It keeps each report as a folder you can open. `conformance.py` tests any sink with [Hurl](https://hurl.dev) 8.1 or later:

```sh
go run ./cmd/ufb sink -dir "$(mktemp -d)" &
python drafts/spec/conformance.py http://127.0.0.1:8788
```

It generates one request per example, then runs the HTTP rules in `hurl/`. `bash ci/sink.sh` does all of this on Linux, including fetching Hurl.

`ufb sink -form form.json` publishes a form, for trying a composer against it.

Still to write: the tracker's API description, annotations, and the generators for SDK types and reference docs.
