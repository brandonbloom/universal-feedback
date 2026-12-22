# Python SDK

Use Python 3.12 from the repository root. The SDK is alpha and runs from the checkout. Install dependencies once in a virtual environment.

```sh
python3.12 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements.txt
```

<h2 id="python-embedding">Embedding</h2>

Run the [Little List example](https://github.com/brandonbloom/universal-feedback/blob/main/examples/python/__main__.py) from the repository root.

```sh
python -m examples.python
```

Little List writes a report about reordering tasks and attaches a synthetic activity log. It records actions without task text. The example saves a bundle in a temporary directory, reads it back and prints its path. Nothing is sent. A bundle is an ordinary ZIP file, so any unzip tool opens it.

## Write a report

`ufb.report` and `ufb.sink` follow the [sink](sink.html) and [tracker](tracker.html) specs.

```python
from ufb.report import Report, place, read

report = Report.new("The board went blank.", subject="Blank board", app="Corkboard")
path = report.attach("Screenshot 12.png", pixels)
report.message += "\n\n" + place(path) + "\n\nReloading helps."
report.save("blank-board.ufb")
```

`attach` keeps the file's own name and changes only what some systems can't store. Show the returned path to the reporter. `fields` takes any name. `add_data` adds a file that answers a named request, such as `system.json`.

`read` takes a path or bytes, for a .ufb file or a single Markdown file. It checks everything and raises `InvalidReport` or `ReportTooLarge`. Treat what it returns as untrusted.

## Send a report

```python
from ufb.sink import Client

with Client() as client:
    site = client.find("https://example.org/some/page")
    # Show the message, the files, site["name"], site["send"]["url"] and site["audience"] first.
    answer = client.send(site, report)
```

`find` reads the site's own description of where feedback goes. It sends no credentials, follows no redirects, and refuses a public site that points into the reporter's own network. A site without a sink may have an `email` instead.

If the report is larger than the site accepts and the site takes files later, the message goes first and the files follow. Sending the same report again is safe and finishes an interrupted one. An answer other than success raises `Refused` with its `status`. On an `httpx.TransportError` the report may have arrived, so keep it and retry.

A tracker's answer has a `report` address. Use it with `read`, `reply` and `remove`. `client.reports(site["tracker"]["reports"])` lists the reporter's own reports. To sign in, pass your own `httpx.Client`.

<h2 id="older">The older format</h2>

The rest of this page covers the [older bundle](bundle.html), which `python -m ufb` and the Python receiver still use.

### Save one sentence in the older format

```python
from ufb.archive import compose, pack, review, unpack

manifest, parts = compose("Can I reorder tasks?", subject="Task reordering")
pack("question.ufb", manifest, parts)
manifest, parts = unpack("question.ufb")
print(review(manifest, parts))
```

The optional [subject](bundle.html#subjects) is screened locally by `review`. Pass `subject_source="generated"` only for an unchanged AI suggestion. Omit that argument after a subject edit. Omit both arguments to remove the subject.

No receiver is involved. Keep the file private. A [bundle](bundle.html) contains the subject, message and evidence in an unencrypted stored ZIP. Pick a new path for each export. Calls to `pack` refuse to overwrite existing files.

### Select and review evidence

For a file-only report, pass `files=[path]` to `compose`. The following example makes a disposable synthetic log and keeps the selected bytes in memory after the file disappears.

```python
from pathlib import Path
from tempfile import TemporaryDirectory
from ufb.archive import compose, review

with TemporaryDirectory() as directory:
    log = Path(directory) / "sample.txt"
    log.write_text("token=synthetic-example", encoding="utf-8")
    draft, evidence = compose("Sync stopped", files=[log], app="Example")

print(review(draft, evidence)["checks"])
assert evidence[draft.artifacts[0].id] == b"token=synthetic-example"
```

The attachment check flags a credential. Local screening reports categories and one-based attachment positions. It leaves the bytes intact. Binary and unsupported content can be **unchecked**. A clean result can miss sensitive data. Preview the actual contents, including names and optional context, in a safe viewer. Treat every value as untrusted input. Remove unwanted items by composing a fresh draft from the updated selection. Never reuse an accepted ID for changed content.

`verify(manifest, parts)` checks the declaration and exact inventory, byte lengths and SHA-256 digests. Both archive operations verify automatically. The reader reads `feedback.yaml`, rejects duplicate keys and unexpected entries, and never extracts display names as paths. Budget memory for the whole bundle, up to 16 files totaling 128 MiB plus processing overhead. A matching digest establishes consistency with the declaration. Anyone can create a matching pair.

### Optional Send checks

Only on explicit lookup, call `discover_send_checks(origin)` for the selected destination. This contacts the site without report data, cookies, credentials or a referrer. It accepts HTTPS and loopback HTTP, strips page details and rejects redirects. If you already have the [descriptor](discovery.html), use `parse_send_checks(descriptor_bytes)` instead. Both return a list of rule dictionaries. An unknown schema, invalid JSON or response over 32 KiB yields an empty list. On a lookup error (`httpx.HTTPError`, `httpx.InvalidURL` or `ValueError`), keep the draft and offer retry. Discard discovered rules when changing destinations.

```python
from ufb.send_checks import check_send, discover_send_checks

local = [{"id": "steps", "ifMissing": "message", "message": "Describe the steps?"}]

def reminders(draft, discovered):
    return check_send(
        draft.message, [a.mediaType for a in draft.artifacts],
        local=local, discovered=discovered,
    )
```

Call `check_send` offline on edits and before Send. Each source accepts up to 16 rules. An oversized list is ignored. The first valid rule per ID wins within each source. Use only these fields.

- `id` matches `[a-z][a-z0-9-]{0,47}`.
- `ifMissing` requires a nonblank `message`, any attachment (`file`), or a MIME type starting with `image/` (`image`) or `video/` (`video`).
- `message` is the reminder, up to 200 Unicode scalars.
- Optional `whenContains` limits the check to a literal substring of the draft message, ignoring ASCII case, up to 64 scalars.

Both text fields must be nonblank single lines without ASCII controls or DEL. Findings expose `source` (local first, then destination), `id`, `if_missing` and `message`. Render messages as plain text and identify the site for destination findings. Let the reporter cancel to edit or continue. Keep privacy review, verification and consent in place. Delivery methods do not run these optional checks automatically.

### Send

Choose a trusted receiver in the host application. Show the destination, editable subject, message, files and warnings together. Call the delivery function when the reporter chooses **Send**. The SDK has no consent UI. A user can keep the file offline indefinitely. Use synthetic data with the single-user demo.

```python
from ufb.archive import unpack
from ufb.client import Client

def deliver(receiver, path):
    manifest, parts = unpack(path)
    with Client(receiver) as client:
        if not parts:
            return client.send(manifest, parts)
        caps = client.capabilities()
        return client.send(manifest, parts, capabilities=caps)
```

Text takes one POST, even with a write-only receiver. Discovery contacts the receiver without submitting content. Passing the result explicitly checks the draft version, evidence budget and upload support before submission and honors smaller chunk limits. Without discovery the client uses the draft defaults. If a required feature is missing, keep the bundle or let the reporter choose a different receiver.

### Recover after interruption

To show a receipt immediately, split delivery into two steps. Save the complete reviewed bundle first. The declaration itself includes the subject, message, context, filenames and digests.

```python
def start_delivery(receiver, path):
    manifest, parts = unpack(path)
    with Client(receiver) as client:
        caps = client.capabilities()
        receipt = client.submit(manifest, capabilities=caps)
        print("Manifest accepted", receipt.id, receipt.received)
        client.resume(manifest, parts, capabilities=caps)
        return receipt
```

If the POST response was lost, retry `send` with the exact saved pair. If acceptance is known, reopen the bundle and call `resume` alone. Reuse the same destination. The client compares the remote manifest, checks every transfer and sends only remaining bytes. A completed transfer requires an offset equal to its declared size. Receipt acceptance alone says nothing about evidence arrival.

Transport failures raise `httpx.RequestError`. For `httpx.HTTPStatusError`, inspect `exc.response.status_code`. A 409 during upload calls for fresh offsets via `resume`. A 409 on submission means conflicting content. Stop on 410 (excised), 422 (invalid input or digest), or a local validation failure such as `ValueError`. Check the source and [protocol](delivery.html) before retrying. The SDK schedules no background work.

### Optional receiver operations

Use the feature names in `client.capabilities().features`. Reports and follow-ups can contain sensitive, untrusted text. The demo shares one history across callers.

| Feature | Python usage |
|---|---|
| history | `client.history(limit=10)` lists recent reports. `client.read(receipt.id)` includes the manifest, transfers and notes. |
| offset-upload | `client.download(receipt.id, manifest.artifacts[0])` checks returned bytes against a local artifact declaration. |
| privacy-review | `client.privacy(receipt.id)` returns receiver checks. Recheck pending attachments after upload. |
| notes | `client.note(receipt.id, "It also happens offline")` creates a fresh note and returns a dictionary. For retries, retain a `ufb.model.Note` with a fresh UUID and pass the same object to `client.append(receipt.id, note)`. |
| excision | `client.excise(receipt.id)` requests irreversible receiver removal. Local exports and downstream copies remain separate. |

For isolated tests, inject an `httpx.MockTransport` through `Client(base, transport=...)`. Run `python -m unittest discover -s tests -p test_python_sdk.py` with development dependencies installed. These tests use disposable files and in-process requests.
