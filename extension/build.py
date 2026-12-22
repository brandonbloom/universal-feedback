"""Package the unpacked Chromium extension without building the website."""

import shutil
from pathlib import Path

ext = Path("extension-build")
ext.mkdir(exist_ok=True)
for name in ["popup.html", "popup.js", "content.js", "manifest.json"]:
    shutil.copy(Path("extension") / name, ext)
shutil.copytree("extension/icons", ext / "icons", dirs_exist_ok=True)
(ext / "web").mkdir(exist_ok=True)
for name in [
    "annotations.js", "archive.js", "client.js", "composer.js", "discovery.js", "draft-fields.js", "draft-media.js", "extension.js", "form.js", "mail.js", "mask-editor.js",
    "media-editor.js", "message.js", "message-editor.js", "privacy.js", "routes.js",
    "selection.js", "send-checks.js", "suggestions.js",
]:
    shutil.copy(Path("web") / name, ext / "web")
