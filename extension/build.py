"""Package the unpacked Chromium extension without building the website."""

import shutil
from pathlib import Path

ext = Path("extension-build")
ext.mkdir(exist_ok=True)
for name in ["popup.html", "popup.js", "content.js", "manifest.json"]:
    shutil.copy(Path("extension") / name, ext)
(ext / "web").mkdir(exist_ok=True)
for name in ["client.js", "archive.js", "routes.js", "discovery.js", "send-checks.js", "annotations.js", "extension.js", "selection.js"]:
    shutil.copy(Path("web") / name, ext / "web")
