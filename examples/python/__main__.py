"""Demonstrate embedded feedback in Little List without a receiver."""

from pathlib import Path
from tempfile import mkdtemp

from ufb.report import Report, read

draft = Report.new(
    "Can I drag a task to the top of the list?",
    subject="Reorder tasks", app="Little List", version="0.1.0",
)
# Record actions without copying task text.
draft.attach("activity.txt", b"Add task\nToggle task\n")

path = Path(mkdtemp(prefix="little-list-")) / "reorder-tasks.ufb"
draft.save(path)
report = read(path)
print(report.fields["subject"], "—", report.message)
print("Files:", list(report.files))
print("Saved:", path)
