# Draft: the next UFB spec

A draft for review. It replaces nothing yet: the working spec is still in `spec/`, and no code uses these files. They live here because the site publishes every JSON file under `spec/`.

- [Sink spec](sink.md): the bundle, sending it, and finding where to send it
- [Tracker spec](tracker.md): following a report, replying, removing it, and saved drafts
- [Decisions](decisions.md): what was decided, why, and what would reopen it
- [Report fields](feedback.schema.json), [site description](destination.schema.json), [sink API](openapi.json) and [tracker report](report.schema.json)
- [Examples](examples/cases.json): good and bad reports with the expected result

Run `python drafts/spec/check.py` to check the schemas and every example. The checker is a small reader written only from the spec.

Still to write: the tracker's API description, annotations, and the generators for SDK types, reference docs and Hurl tests.
