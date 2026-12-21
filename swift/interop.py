"""Run from the repository root with the Python SDK dependencies installed."""

import os
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

from ufb.archive import unpack

with TemporaryDirectory() as directory:
    subprocess.run(
        ["swift", "test", "--package-path", "swift", "--filter", "ArchiveTests.testExport"],
        env={**os.environ, "UFB_SWIFT_FIXTURES": directory},
        check=True,
    )
    note, empty = unpack(Path(directory, "note.ufb"))
    assert note.message == "🎧" and not empty
    manifest, parts = unpack(Path(directory, "files.ufb"))
    text, binary = manifest.artifacts
    assert text.name == "../../🎧.txt" and text.profile == "example.org/test/v1"
    assert text.source == "Synthetic"
    assert parts == {text.id: b"abc", binary.id: bytes([0, 255, 128])}
