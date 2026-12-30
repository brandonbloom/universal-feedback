# The UFB spec

- [Sink spec](sink.md): the bundle, sending it, finding where to send it, and asking for details
- [Destination resolution](destinations.md) and [matcher examples](examples/destinations.json) for independent composers
- [Tracker spec](tracker.md): following a report, replying, removing it, and saved drafts
- [Identity spec](identity.md): asking or requiring to know who is writing, signing in, and proof from a device
- [Decision log](decisions.md): what was decided, why, and what would reopen it. It is a working document, so it stays off the site.
- [Report fields](feedback.schema.json), [site description](destination.schema.json), [form](form.schema.json), [annotations](annotations.schema.json), [sink API](openapi.json) and [tracker report](report.schema.json)
- [Examples](examples/cases.json): good and bad reports with the expected result
- [security.txt examples](examples/security.json): what a composer finds in each file
- [Composer examples](examples/composer.json): how a message splits into text and files, and which form fields show

Every JSON file here is published with the site, along with the sink, destination, tracker and identity specs.

Run `python spec/check.py` to check the schemas and every example. The checker is a small reader written only from the spec.

## Test a sink

`ufb-server sink` runs the Go sink on this computer. It keeps each report as a folder you can open. `conformance.py` tests any sink with [Hurl](https://hurl.dev) 8.1 or later:

```sh
go run ./cmd/ufb-server sink --dir "$(mktemp -d)" &
python spec/conformance.py http://127.0.0.1:8788
```

It generates one request per example, then runs the HTTP rules in `hurl/`. `bash ci/sink.sh` does all of this on Linux, including fetching Hurl.

`ufb-server sink --form form.json` publishes a form, for trying a composer against it. `ufb-server sink --tracker` also serves the reporter's side of the tracker spec.

## The format before this one

It is gone from the code. To read a report from before edition 2026.12.22, check out commit `a1401f9`. Its Python SDK opens the older format and writes this one.

Still to write: the tracker's API description, and the generators for SDK types and reference docs.
