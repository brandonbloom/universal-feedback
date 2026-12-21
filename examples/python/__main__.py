"""Demonstrate embedded feedback in Little List without a receiver."""

from pathlib import Path
from tempfile import TemporaryDirectory, mkdtemp

from ufb.archive import compose, pack, review, unpack

with TemporaryDirectory() as directory:
    # Record actions without copying task text.
    activity = Path(directory) / "activity.txt"
    activity.write_text("Add task\nToggle task\n", encoding="utf-8")
    draft, evidence = compose(
        "Can I drag a task to the top of the list?",
        files=[activity],
        subject="Reorder tasks",
        app="Little List",
        reporting_app="Little List",
        reporting_app_version="0.1.0",
    )

path = Path(mkdtemp(prefix="little-list-")) / "reorder-tasks.ufb"
pack(path, draft, evidence)
report, parts = unpack(path)
print(report.subject, "—", report.message)
print("Attachment:", report.artifacts[0].name)
print("Privacy checks:", review(report, parts)["checks"])
print("Saved:", path)
