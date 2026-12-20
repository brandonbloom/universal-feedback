"""Exercise the actual popup module in Chromium with a fake visible-tab API.

There is no install, real screen access or receiver in this component test.
"""

import json
import os
import shutil
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import sync_playwright

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ufb.archive import unpack

root = Path("extension-build").resolve()
manifest = json.loads((root / "manifest.json").read_text())
assert manifest["permissions"] == ["activeTab"] and "host_permissions" not in manifest
origin = "https://popup.test"
assets = {"/" + str(f.relative_to(root)): f for f in root.rglob("*") if f.is_file()}


def asset(route):
    url = urlparse(route.request.url)
    if url.hostname == "popup.test" and url.path in assets:
        route.fulfill(path=assets[url.path])
    else:
        route.abort()


with tempfile.TemporaryDirectory() as tmp, sync_playwright() as p:
    browser = p.chromium.launch(
        executable_path=os.getenv("CHROMIUM") or shutil.which("chromium")
    )
    page = browser.new_page()
    page.set_default_timeout(10000)
    page.route("**/*", asset)
    page.add_init_script("""
    window.chrome.tabs={captureVisibleTab:async()=>{
      const c=document.createElement("canvas");
      c.width=c.height=2;
      return c.toDataURL("image/png")
    }};
    """)
    page.goto(origin + "/" + manifest["action"]["default_popup"])
    page.get_by_label("Message").fill("Standalone note")
    page.get_by_text("Capture visible tab").click()
    page.get_by_text("Remove screenshot").wait_for()
    with page.expect_download() as event:
        page.get_by_text("Save bundle").click()
    path = Path(tmp) / "tab.ufb"
    event.value.save_as(path)
    note, parts = unpack(path)
    assert note.message == "Standalone note"
    assert next(iter(parts.values())).startswith(b"\x89PNG")
    browser.close()
    print("Popup offline export with simulated capture OK")
