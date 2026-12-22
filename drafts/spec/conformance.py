"""Test any UFB sink with Hurl.

    python drafts/spec/conformance.py http://127.0.0.1:8788

Sends every example report and checks the HTTP rules. It leaves test reports
behind, so point it at a disposable sink. Extra arguments go to Hurl, such as
--report-junit results.xml.
"""

import json
import os
import subprocess
import sys
import tempfile
from hashlib import sha256
from pathlib import Path
from urllib.parse import urljoin
from urllib.request import urlopen
from uuid import uuid4

from jsonschema import Draft202012Validator

from check import HERE, encode, load

ACCEPTED = "HTTP *\n[Asserts]\nstatus >= 200\nstatus < 300\n"


def write_examples(folder):
    """Generate one Hurl request per example."""
    requests = []
    for number, case in enumerate(load("examples/cases.json"), 1):
        text = "markdown" in case
        name = f"example-{number}.{'md' if text else 'ufb'}"
        (folder / name).write_bytes(encode(case))
        requests.append(
            f"# {case['name']}\nPOST {{{{send}}}}\n"
            f"Content-Type: {'text/markdown' if text else 'application/zip'}\n"
            f"file,{name};\n" + (ACCEPTED if case["accept"] else "HTTP 400\n")
        )
    (folder / "examples.hurl").write_text("\n".join(requests))


def write_bundles(folder):
    """Prepare the bundles the handwritten tests use, with new IDs each run."""
    def save(name, entries, **options):
        (folder / name).write_bytes(encode({"entries": entries, **options}))

    head = ["feedback.md", f"---\nid: {uuid4()}\n---\nHi\n"]
    log = ["attachments/a.log", "abc"]
    save("retry.ufb", [head, log])
    save("retry-repacked.ufb", [log, head], deflate=True)
    save("retry-new-message.ufb", [[head[0], head[1] + "More\n"], log])
    save("retry-new-file.ufb", [head, [log[0], "abd"]])

    files = {"first.log": b"first", "second.log": b"second"}
    listed = "".join(
        f"  - path: attachments/{name}\n    size: {len(body)}\n"
        f"    sha256: {sha256(body).hexdigest()}\n    later: true\n"
        for name, body in files.items()
    )
    save("later.ufb", [["feedback.md", f"---\nid: {uuid4()}\nfiles:\n{listed}---\nHi\n"]])
    files |= {"wrong.log": b"fjrst", "short.log": b"firs", "extra.log": b"first!"}
    for name, body in files.items():
        (folder / name).write_bytes(body)
    (folder / "long.md").write_bytes(b"a" * (64 << 10))


def main(site, *options):
    with urlopen(urljoin(site, "/.well-known/ufb.json")) as response:
        description = json.load(response)
    Draft202012Validator(load("destination.schema.json")).validate(description)
    send = description["send"]
    tests = ["sending.hurl", "later.hurl" if send.get("later") else "no-later.hurl"]
    with tempfile.TemporaryDirectory() as name:
        folder = Path(name)
        write_examples(folder)
        write_bundles(folder)
        return subprocess.call([
            os.environ.get("HURL", "hurl"), "--test", "--continue-on-error",
            "--file-root", name, "--variable", f"send={urljoin(site, send['url'])}", *options,
            str(folder / "examples.hurl"), *(str(HERE / "hurl" / test) for test in tests),
        ])


if __name__ == "__main__":
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    raise SystemExit(main(*sys.argv[1:]))
