"""Package the unpacked Chromium extension without building the website.

Safari ships the same files. See apps/safari/extension.yml.
"""

import shutil
from pathlib import Path

ext = Path("extension-build")
shutil.rmtree(ext, ignore_errors=True)
shutil.copytree("extension", ext, ignore=shutil.ignore_patterns("*.py", "__pycache__", ".*"))
shutil.copy("LICENSE", ext / "LICENSE.txt")
(ext / "web").mkdir()
for module in Path("web").glob("*.js"):
    shutil.copy(module, ext / "web")
