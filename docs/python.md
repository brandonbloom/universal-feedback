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
    # Show the message, the files, site["name"], site["send"]["url"] and site["visibility"] first.
    answer = client.send(site, report)
```

`find` reads the site's own description of where feedback goes. It sends no credentials, follows no redirects, and refuses a public site that points into the reporter's own network. A site without a sink may have an `email` instead.

If the report is larger than the site accepts and the site takes files later, the message goes first and the files follow. Sending the same report again is safe and finishes an interrupted one. An answer other than success raises `Refused` with its `status`. On an `httpx.TransportError` the report may have arrived, so keep it and retry.

A tracker's answer has a `report` address. Use it with `read`, `reply` and `remove`. `client.reports(site["tracker"]["reports"])` lists the reporter's own reports. To sign in, pass your own `httpx.Client`.
