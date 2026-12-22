"""Run from the repository root with the Python SDK dependencies installed."""

import json
import os
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

import jsonschema

from ufb.archive import unpack
from ufb.report import read

with TemporaryDirectory() as directory:
    subprocess.run(
        ["swift", "test", "--package-path", "swift", "--filter", "testExport"],
        env={**os.environ, "UFB_SWIFT_FIXTURES": directory, "UFB_SWIFT_REPORTS": directory},
        check=True,
    )
    report = read(Path(directory, "report.ufb"))
    assert report.message == "First\n\n![50% \\[1\\].png](<attachments/50%25 [1].png>)\n\nThen\n"
    assert report.fields["app"] == "Swift" and report.fields["Odd: name"] == '\x7f"\\\t🎧'
    comments = json.loads(report.files.pop("data/annotations.json"))
    jsonschema.validate(comments, json.loads(Path("spec/annotations.schema.json").read_text()))
    assert report.files == {"attachments/-..-🎧.txt": b"abc", "attachments/50% [1].png": bytes([0, 255, 128])}
    assert len(read(Path(directory, "feedback.md")).later) == 3

    # The Mac and iPhone apps still write this one.
    note, empty = unpack(Path(directory, "note.ufb"))
    assert note.message == "🎧" and not empty
    manifest, parts = unpack(Path(directory, "files.ufb"))
    text, binary = manifest.artifacts
    assert text.name == "../../🎧.txt" and text.profile == "example.org/test/v1"
    assert text.source == "Synthetic"
    assert parts == {text.id: b"abc", binary.id: bytes([0, 255, 128])}
