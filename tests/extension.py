"""Offline popup tests. Pass --installed for a real Chromium toolbar capture."""

import base64
import json
import os
import re
import shutil
import struct
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import sync_playwright

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ufb.archive import unpack

root = Path("extension-build").resolve()
manifest = json.loads((root / "manifest.json").read_text())
assert manifest["permissions"] == ["activeTab", "scripting"] and "host_permissions" not in manifest
for size in (16, 32, 48, 64, 96, 128, 256, 512):
    icon = (root / manifest["icons"][str(size)]).read_bytes()
    assert icon.startswith(b"\x89PNG\r\n\x1a\n")
    assert struct.unpack_from(">II", icon, 16) == (size, size)
origin = "https://popup.test"
assets = {"/" + str(f.relative_to(root)): f for f in root.rglob("*") if f.is_file()}


def asset(route):
    url = urlparse(route.request.url)
    if url.hostname == "popup.test" and url.path in assets:
        route.fulfill(path=assets[url.path])
    else:
        route.abort()


def installed(p, tmp, executable):
    # A browser-level DevTools action grants activeTab just like the toolbar.
    context = p.chromium.launch_persistent_context(
        tmp,
        channel="chromium" if not executable else None,
        executable_path=executable,
        ignore_default_args=["--disable-extensions"],
        args=["--enable-unsafe-extension-debugging", f"--load-extension={root}"],
    )
    page = context.pages[0]
    page.set_default_timeout(10000)
    page.goto("chrome://extensions")
    extension_id = page.locator("extensions-item").get_attribute("id")
    page.route("**/*", lambda route: route.fulfill(
        content_type="text/html", body='<body style="background:#ff0044">Sample</body>'
    ))
    page.goto("https://example.test/synthetic")
    page.screenshot()  # Wait for a rendered frame.
    browser = context.browser.new_browser_cdp_session()
    tabs = browser.send("Target.getTargets", {"filter": [{"type": "tab"}]})
    tab, = tabs["targetInfos"]
    browser.send("Extensions.triggerAction", {"targetId": tab["targetId"], "id": extension_id})
    url = f"chrome-extension://{extension_id}/popup.html"
    for _ in range(100):
        targets = browser.send("Target.getTargets")["targetInfos"]
        popup = next((t for t in targets if t["url"] == url), None)
        if popup:
            break
        page.wait_for_timeout(50)
    assert popup, "Toolbar popup did not open"
    # Playwright doesn't expose the toolbar popup as a regular Page.
    session = browser.send("Target.attachToTarget", {"targetId": popup["targetId"]})
    replies = []
    browser.on("Target.receivedMessageFromTarget", lambda e: replies.append(json.loads(e["message"])))
    expression = """(async () => {
      if (document.readyState !== 'complete')
        await new Promise(resolve => window.addEventListener('load', resolve));
      for (let i = 0; i < 80 && document.querySelector('#capture').disabled; ++i)
        await new Promise(resolve => setTimeout(resolve, 25));
      if (!document.querySelector('#review.suggestion')) throw Error("Missing suggestion");
      document.querySelector('#include-image').click();
      const canvas = document.querySelector('canvas');
      return Array.from(canvas.getContext('2d').getImageData(100,100,1,1).data);
    })()"""
    browser.send("Target.sendMessageToTarget", {
        "sessionId": session["sessionId"],
        "message": json.dumps({
            "id": 1, "method": "Runtime.evaluate",
            "params": {"expression": expression, "returnByValue": True, "awaitPromise": True},
        }),
    })
    for _ in range(100):
        if any(r.get("id") == 1 for r in replies):
            break
        page.wait_for_timeout(50)
    reply = next((r for r in replies if r.get("id") == 1), {})
    assert reply["result"]["result"]["value"] == [255, 0, 68, 255], reply
    context.close()
    print("Installed toolbar action and activeTab capture OK")


def download(page, tmp):
    with page.expect_download() as event:
        page.locator("#save").click()
    path = Path(tmp) / "tab.ufb"
    if page.locator("#report-subject").input_value() == "Example":
        assert event.value.suggested_filename == "example.ufb"
    elif not page.locator("#report-subject").input_value():
        assert event.value.suggested_filename == "feedback.ufb"
    event.value.save_as(path)
    assert b"popup.test" not in path.read_bytes()
    return unpack(path)


with tempfile.TemporaryDirectory() as tmp, sync_playwright() as p:
    executable = os.getenv("CHROMIUM") or shutil.which("chromium")
    browser = p.chromium.launch(executable_path=executable)
    page = browser.new_page()
    page.set_default_timeout(10000)
    page.route("**/*", asset)
    errors = []
    page.on("pageerror", lambda error: errors.append(str(error)))
    page.add_init_script("""
    window.chrome ??= {};
    window.chrome.scripting ??= {};
    Object.defineProperty(window, "browser", {value: window.chrome});
    window.calls = 0;
    window.denied = true;
    window.opened = [];
    window.activePage = "https://site.test/private?q=secret";
    window.chrome.tabs = {
      query: async () => [{id: 1, url: activePage}],
      create: async options => opened.push(options),
      captureVisibleTab: async () => {
      calls++;
      if (denied) throw Error("Denied");
      const c = document.createElement("canvas");
      c.width = 1200;
      c.height = 600;
      const ctx = c.getContext("2d");
      ctx.fillStyle = "white";
      ctx.fillRect(0,0,1200,600);
      ctx.fillStyle = "red";
      ctx.fillRect(400,200,400,200);
      return c.toDataURL();
    }};
    """)
    from ufb.model import DESTINATION_SCHEMA, MANIFEST_SCHEMA, VERSION
    lookups, submitted = [], []
    delivery = [{"url": "/feedback", "auth": "none", "method": "form", "accepts": ["text"]}]
    cors = {"Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "Idempotency-Key, Content-Type"}
    def accept(route):
        req = route.request
        assert "referer" not in req.headers and "cookie" not in req.headers
        if req.method == "OPTIONS":
            route.fulfill(status=204, headers=cors)
        elif req.method == "GET":
            assert req.url == "https://site.test/ufb"
            route.fulfill(json={"ufb": VERSION, "features": ["offset-upload"], "maxBytes": 10000}, headers=cors)
        elif req.url.endswith("/submissions"):
            report = req.post_data_json
            assert report["$schema"] == MANIFEST_SCHEMA and "ufb" not in report
            submitted.append(report["message"])
            route.fulfill(json={"id": report["id"]}, headers=cors)
        else:
            assert req.url == "https://site.test/feedback"
            assert b"Standalone note" in req.post_data_buffer or b"drop payload" in req.post_data_buffer or (
                b'selection.txt' in req.post_data_buffer and b"<i>Selected words</i>" in req.post_data_buffer)
            assert b"secret" not in req.post_data_buffer
            submitted.append(req.headers["idempotency-key"])
            if b"selection.txt" in req.post_data_buffer:
                route.fulfill(json={"id": "example-42", "url": "https://invalid.test"}, headers=cors)
            else:
                route.fulfill(status=204, headers=cors)

    def lookup(route):
        lookups.append(route.request.url)
        route.fulfill(headers={"Access-Control-Allow-Origin": "*"}, json={
            "$schema": DESTINATION_SCHEMA,
            "delivery": delivery,
            "organization": "Example Library",
            "name": "<b>Reader</b>",
            "sendChecks": [{"id": "layout", "whenContains": "layout", "ifMissing": "image",
                            "message": "<b>Add the layout</b>"}],
        })
    page.route("https://site.test/**", accept)
    endpoint = "https://site.test/.well-known/ufb.json"
    page.route(endpoint, lambda route: route.fulfill(headers=cors, json={
        "$schema": DESTINATION_SCHEMA, "email": "feedback@example.org",
    }))
    page.goto(origin + "/" + manifest["action"]["default_popup"])
    page.get_by_text("feedback@example.org", exact=True).wait_for()
    page.get_by_label("Message").fill("Email example")
    with page.expect_download() as event:
        page.get_by_role("button", name="Save email draft").click()
    assert event.value.suggested_filename == "feedback.eml"
    assert b"To: feedback@example.org\r\n" in event.value.path().read_bytes()
    assert not submitted and page.get_by_label("Message").input_value() == "Email example"
    page.unroute(endpoint)
    page.route(endpoint, lookup)
    page.goto(origin + "/" + manifest["action"]["default_popup"])
    message = page.get_by_label("Message")
    capture = page.locator("#capture")
    save = page.locator("#save")
    page.locator("#capture:enabled").wait_for()
    assert save.is_disabled() and page.evaluate("calls") == 1
    assert message.evaluate("el => el === document.activeElement")
    page.keyboard.press("Tab")
    assert page.locator("#attach").evaluate("el => el.matches(':focus-visible')")
    page.keyboard.press("Tab")
    assert capture.evaluate("el => el.matches(':focus-visible')")
    assert capture.get_attribute("aria-expanded") == "false"
    subject = page.get_by_label("Subject (optional)")
    subject.fill("Example")
    assert save.is_disabled()
    message.fill("Standalone note")
    page.locator("#origin").wait_for()
    assert page.locator("#origin").inner_text() == "https://site.test"
    assert page.locator("#names bdi").all_text_contents() == ["Example Library", "<b>Reader</b>"]
    assert page.locator("#names b").count() == 0
    assert page.locator("#endpoint").is_hidden()
    page.locator("#address summary").click()
    assert page.locator("#endpoint").inner_text() == "https://site.test/feedback"
    page.locator("#address summary").click()
    assert message.bounding_box()["height"] >= 120
    assert page.locator("body").bounding_box()["width"] == 520
    page.set_viewport_size({"width": 320, "height": 580})
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    page.set_viewport_size({"width": 1280, "height": 720})
    checks = page.get_by_role("dialog", name="Send checks")
    message.fill("The layout changed")
    save.click()
    assert "Destination · <b>Add the layout</b>" in checks.inner_text() and checks.locator("b").count() == 0
    checks.get_by_text("Cancel").click()
    assert message.input_value() == "The layout changed"
    save.click()
    with page.expect_download() as event:
        checks.get_by_text("Continue").click()
    note, parts = unpack(event.value.path())
    assert note.message == "The layout changed" and not parts
    message.fill("Standalone note")
    assert lookups == ["https://site.test/.well-known/ufb.json"]
    capture.click()
    page.get_by_text("Capture failed.", exact=False).wait_for()
    note, parts = download(page, tmp)
    assert note.message == "Standalone note" and not parts
    assert note.subject == "Example" and note.subjectSource is None
    send = page.locator("#send")
    assert submitted == []
    send.click()
    page.locator("output button[aria-expanded]").wait_for()
    assert submitted == [str(note.id)]
    assert page.locator("output button[aria-expanded]").inner_text() == "#1"
    assert re.fullmatch(r"Feedback #\d+ sent", page.locator("output").inner_text().strip())
    page.locator("output button[aria-expanded]").click()
    assert "Reference" in page.locator("output").inner_text()
    assert page.locator("output code").inner_text() == str(note.id)[:8]
    assert "from your draft" in page.locator("output").inner_text()
    page.get_by_role("button", name="Show full reference").click()
    assert page.locator("output code").inner_text() == str(note.id)
    page.get_by_role("button", name="Show short reference").click()
    assert page.locator("output code").inner_text() == str(note.id)[:8]
    delivery[0]["maxBodyBytes"] = 20
    message.fill("Short")
    page.locator("#discover").click()
    page.locator("#discover:enabled").wait_for()
    send.click()
    page.get_by_text("cannot accept the full report", exact=False).wait_for()
    assert submitted == [str(note.id)]
    delivery[0] = {"url": "/ufb", "auth": "none", "method": "resumable", "accepts": ["text"]}
    page.locator("#discover").click()
    page.get_by_text("original destination is unavailable", exact=False).wait_for()
    assert send.is_disabled()
    message.fill("Contact reporter@example.test")
    assert page.locator("#endpoint").text_content() == "https://site.test/ufb"
    send.click()
    warnings = checks.inner_text()
    assert warnings.count("destination changed") == 1
    assert warnings.count("potentially sensitive text") == 1
    assert "reporter@example.test" not in warnings and "https://site.test/ufb" in warnings
    checks.get_by_text("Cancel").click()
    assert submitted == [str(note.id)]
    message.fill("New draft")
    send.click()
    assert "destination changed" in checks.inner_text()
    assert "potentially sensitive text" not in checks.inner_text()
    checks.get_by_text("Continue").click()
    page.locator("output button[aria-expanded]").wait_for()
    assert submitted == [str(note.id), "New draft"]
    assert page.locator("output button[aria-expanded]").inner_text() == "#2"
    assert re.fullmatch(r"Feedback #\d+ sent", page.locator("output").inner_text().strip())
    page.locator("output button[aria-expanded]").click()
    assert "Reference" in page.locator("output").inner_text()
    assert page.locator("output code").inner_text()
    message.fill("Standalone note")
    assert lookups == ["https://site.test/.well-known/ufb.json"] * 3
    lookups.clear()
    subject.fill("")
    page.evaluate("denied = false")

    capture.click()
    canvas = page.locator("canvas")
    canvas.wait_for()
    assert capture.get_attribute("aria-expanded") == "true"
    assert capture.inner_text() == "Remove screenshot"
    page.emulate_media(color_scheme="dark")
    page.set_viewport_size({"width": 320, "height": 600})
    assert page.evaluate("document.documentElement.scrollWidth <= innerWidth")
    assert save.bounding_box()["y"] < 600
    page.set_viewport_size({"width": 408, "height": 600})
    canvas.evaluate("el => el.scrollIntoView({block:'center'})")
    box = canvas.bounding_box()
    mouse = page.mouse
    mouse.move(box["x"] + box["width"] * .75, box["y"] + box["height"] * .75)
    mouse.down()
    mouse.move(box["x"] + box["width"] * .25, box["y"] + box["height"] * .25)
    assert save.is_disabled()
    mouse.up()
    note, parts = download(page, tmp)
    artifact, = note.artifacts
    assert note.message == "Standalone note" and artifact.profile == "screenshot"
    png = parts[artifact.id]
    assert png.startswith(b"\x89PNG")
    assert page.evaluate("""async data => {
      const image = new Image();
      image.src = "data:image/png;base64," + data;
      await image.decode();
      const c = document.createElement("canvas");
      c.width = image.width;
      c.height = image.height;
      const ctx = c.getContext("2d");
      ctx.drawImage(image, 0, 0);
      const pixels = ctx.getImageData(0,0,c.width,c.height).data;
      for (let i = 0; i < pixels.length; i += 4) {
        if (pixels[i] !== pixels[i+1] || pixels[i+3] !== 255) return false;
      }
      return c.width === 1200 && c.height === 600 && pixels[0] === 255 &&
        pixels[(300*1200+600)*4] === 0;
    }""", base64.b64encode(png).decode())
    message.fill("")
    note, parts = download(page, tmp)
    assert note.message is None and list(parts.values()) == [png]
    capture.click()
    assert save.is_disabled() and canvas.is_hidden()
    message.fill("See attached screenshot")
    save.click()
    page.get_by_role("button", name="Cancel", exact=True).click()
    assert message.input_value() == "See attached screenshot"
    save.click()
    with page.expect_download() as missing:
        page.get_by_role("button", name="Continue").click()
    note, parts = unpack(missing.value.path())
    assert note.message == "See attached screenshot" and not parts
    message.fill("See attached video")
    page.locator("#pick-video").set_input_files(
        dict(name="clip.webm", mimeType="video/webm", buffer=b"sample video")
    )
    note, parts = download(page, tmp)
    assert note.artifacts[0].mediaType == "video/webm" and list(parts.values()) == [b"sample video"]
    page.get_by_role("button", name="Remove video").click()
    assert page.locator("video").is_hidden()
    docs = "https://www.brandonbloom.name/universal-feedback/"
    local = "http://127.0.0.1:57704"
    destination = {"method": "resumable", "url": local + "/ufb", "auth": "none", "accepts": ["text", "files"]}
    def dogfood(route):
        lookups.append(route.request.url)
        route.fulfill(headers={"Access-Control-Allow-Origin": "*"}, json={
            "$schema": DESTINATION_SCHEMA, "delivery": [destination],
            "sendChecks": [{"id": "demo", "ifMissing": "video", "whenContains": "demo",
                            "message": "Include a demonstration"}],
        })
    page.route("https://www.brandonbloom.name/**", dogfood)
    page.route(local + "/**", lambda route: (lookups.append(route.request.url), route.abort()))
    page.evaluate("url => activePage = url", docs + "index.html?q=secret#private")
    message.fill("Check the local collector")
    page.locator("#discover").click()
    page.locator("#origin").wait_for()
    assert page.locator("#origin").inner_text() == local
    assert page.locator("#names").is_hidden()
    assert page.locator("#endpoint").text_content() == local + "/ufb/form"
    assert lookups == [docs + ".well-known/ufb.json"]
    assert page.evaluate("opened") == []
    message.fill("The layout changed in the demo")
    send.click()
    assert "Include a demonstration" in checks.inner_text()
    assert "Add the layout" not in checks.inner_text()
    checks.get_by_text("Cancel").click()
    message.fill("Changed draft")
    capture.click()
    canvas.wait_for()
    note, parts = download(page, tmp)
    assert note.message == "Changed draft" and len(parts) == 1
    assert len(lookups) == 1
    # Simulate the isolated top frame with a pinned URL and intercepted fetch.
    page.evaluate("""() => {
      window.posts = [];
      window.chrome.scripting.executeScript = async ({target, func, args}) => {
        if (target.tabId !== 1 || target.frameIds.join() !== "0") throw Error();
        const submit = Function("location", "fetch", "return (" + func.toString() + ")")(
          new URL(activePage), async (url, options) => {
            const req = new Request(url, options);
            const form = await req.formData();
            posts.push([url, req.method, req.credentials, req.redirect, req.referrerPolicy,
              req.headers.get("Idempotency-Key"), form.get("message"), form.get("file").name]);
            return {ok: posts.length > 1};
          });
        return [{result: await submit(...args)}];
      };
    }""")
    send.click()
    page.get_by_text("Draft kept", exact=False).wait_for()
    assert len(page.evaluate("posts")) == 1, page.locator("output").inner_text()
    assert message.input_value() == "Changed draft"
    send.click()
    page.locator("output button[aria-expanded]").wait_for()
    assert send.is_disabled()
    expected = [local + "/ufb/form", "POST", "omit", "error", "no-referrer",
                str(note.id), "Changed draft", "screenshot.png"]
    assert page.evaluate("posts") == [expected, expected]
    assert re.fullmatch(r"Feedback #\d+ sent", page.locator("output").inner_text().strip())
    page.locator("output button[aria-expanded]").click()
    assert "Reference" in page.locator("output").inner_text()
    assert page.locator("output code").inner_text() == str(note.id)[:8]
    assert "from your draft" in page.locator("output").inner_text()
    page.get_by_role("button", name="Show full reference").click()
    assert page.locator("output code").inner_text() == str(note.id)
    page.get_by_role("button", name="Show short reference").click()
    assert page.locator("output code").inner_text() == str(note.id)[:8]
    page.evaluate("activePage = 'http://localhost:8787/builder.html'")
    message.fill("Local docs")
    send.click()
    page.get_by_text("The page changed", exact=False).first.wait_for()
    assert len(page.evaluate("posts")) == 2 and send.is_disabled()
    page.locator("#discover").click()
    page.locator("#origin").wait_for()
    assert page.locator("#origin").inner_text() == local
    assert page.locator("#names").is_hidden()
    assert page.locator("#endpoint").text_content() == local + "/ufb/form"
    send.click()
    page.locator("output button[aria-expanded]").wait_for()
    assert len(page.evaluate("posts")) == 3 and len(lookups) == 1
    page.evaluate("url => activePage = url", docs)
    message.fill("Changed draft")
    destination["url"] = "http://127.0.0.1:57705/ufb"
    page.locator("#discover").click()
    page.get_by_text("No supported destination", exact=False).wait_for()
    assert send.is_disabled()
    assert message.input_value() == "Changed draft" and save.is_enabled()
    message.fill("The demo changed")
    download(page, tmp)  # Failed rediscovery cleared the old suggestion.
    page.evaluate("url => activePage = url", docs.rstrip("/") + "-other/index.html")
    page.locator("#discover").click()
    page.locator("#discover:enabled").wait_for()
    assert lookups[-1] == "https://www.brandonbloom.name/.well-known/ufb.json"
    assert send.is_disabled()
    assert page.evaluate("localStorage.length") == 0
    page.locator("#more").click()
    page.locator("#remember").check()
    page.keyboard.press("Escape")
    subject.fill("Search failed")
    message.fill("Pressing enter does nothing.")
    download(page, tmp)
    message.fill("Unfinished draft")
    page.locator("#open").click()
    assert page.locator("#exports summary").count() == 1
    page.locator("#exports summary").focus()
    page.keyboard.press("Enter")
    assert page.locator("#exports article").inner_text() == "Pressing enter does nothing."
    assert "screenshot.png" in page.locator("#exports").inner_text()
    assert page.evaluate("opened") == []
    back_to_draft = page.get_by_role("button", name="Back to draft")
    back_to_draft.click()
    assert message.evaluate("el => el === document.activeElement")
    assert subject.input_value() == "Search failed"
    assert message.input_value() == "Unfinished draft" and canvas.is_visible()
    page.reload()
    assert page.locator("#remember").is_checked()
    page.locator("#open").click()
    back_to_draft.click()
    assert message.evaluate("el => el === document.activeElement")
    assert message.input_value() == "" and subject.input_value() == ""
    page.locator("#open").click()
    assert "Search failed" in page.locator("#exports summary").inner_text()
    assert "data:image" not in page.evaluate("JSON.stringify(localStorage)")
    page.locator("#clear").click()
    assert "No exports" in page.locator("#exports").inner_text()
    page.locator("#studio").click()
    assert page.evaluate("opened.at(-1).url") == local + "/app/#recent"
    page.add_init_script("window.denied = false")
    page.reload()
    include_image = page.locator("#include-image")
    include_image.wait_for()
    assert save.is_enabled() and canvas.is_visible()
    assert include_image.get_attribute("aria-pressed") == "true"
    assert "Selected by default" in page.locator("#instructions").inner_text()
    message.fill("Sample")
    save.click()
    assert "Screenshot" in checks.inner_text()
    checks.get_by_text("Cancel").click()
    assert message.input_value() == "Sample"
    save.click()
    with page.expect_download() as event:
        checks.get_by_text("Save with screenshot").click()
    note, parts = unpack(event.value.path())
    assert len(parts) == 1 and page.evaluate("calls") == 1
    page.locator("#exclude-image").click()
    assert not download(page, tmp)[1]
    include_image.click()
    note, parts = download(page, tmp)
    assert len(parts) == 1 and page.evaluate("calls") == 1
    page.reload()
    include_image.wait_for()
    capture.click()
    assert canvas.is_hidden() and canvas.evaluate("el => el.width") == 0

    page.add_init_script("""
      window.selectionCalls = 0;
      chrome.scripting = {executeScript: async ({target, func}) => {
        if (target.tabId !== 1 || target.frameIds.join() !== '0') throw Error();
        selectionCalls++;
        const sample = document.createElement("div");
        sample.textContent = "<i>Selected words</i>";
        document.body.append(sample);
        const active = document.activeElement;
        sample.tabIndex = -1;
        sample.focus();
        const selection = getSelection();
        selection.selectAllChildren(sample);
        const result = func();
        selection.removeAllRanges();
        sample.remove();
        active.focus();
        return [{result}];
      }};
    """)
    delivery[0] = {"url": "/feedback", "auth": "none", "method": "form", "accepts": ["text", "files"]}
    page.reload()
    page.locator("#snippet").wait_for()
    assert page.locator("#snippet").inner_text() == "<i>Selected words</i>"
    assert page.locator("#snippet i").count() == 0
    assert page.evaluate("selectionCalls") == 1 and save.is_enabled()
    send.click()
    assert checks.get_by_text("Send with screenshot").is_visible()
    assert "Screenshot selected by default" in checks.inner_text()
    page.keyboard.press("Escape")
    assert len(submitted) == 2
    message.fill("Sample")
    save.click()
    assert "Selected text" in checks.inner_text() and "Screenshot" in checks.inner_text()
    checks.get_by_text("Add all", exact=True).click()
    page.locator("#include-text[aria-pressed=true]").wait_for()
    page.locator("#exclude-all").click()
    assert not download(page, tmp)[1]
    page.locator("#include-all").click()
    page.locator("#exclude-image").click()
    message.fill("")
    note, parts = download(page, tmp)
    part, = note.artifacts
    assert part.name == "selection.txt" and part.mediaType == "text/plain"
    assert parts[part.id] == b"<i>Selected words</i>"
    assert "Selected words" not in page.evaluate("JSON.stringify(localStorage)")
    send.click()
    assert "https://site.test" in checks.inner_text() and "selected text" in checks.inner_text()
    checks.get_by_text("Cancel").click()
    assert len(submitted) == 2
    send.click()
    checks.get_by_text("Continue").click()
    page.locator("output button[aria-expanded]").wait_for()
    assert submitted[-1] == str(note.id)
    assert re.fullmatch(r"Feedback #\d+ sent", page.locator("output").inner_text().strip())
    page.locator("output button[aria-expanded]").click()
    assert "Reference" in page.locator("output").inner_text()
    assert page.locator("output code").inner_text() == "example-42"
    assert "from your draft" not in page.locator("output").inner_text()
    assert page.locator("output button").count() == 1
    assert "invalid.test" not in page.locator("output").inner_text()
    assert "example-42" not in page.evaluate("JSON.stringify(localStorage)")
    page.locator("#open").click()
    sent_row = page.locator("#exports details").first
    assert "Sent to https://site.test" in sent_row.locator("summary").inner_text()
    sent_row.locator("summary").click()
    assert "selection.txt" in sent_row.inner_text()
    assert "Selected words" not in page.evaluate("JSON.stringify(localStorage)")
    page.locator("#back").click()
    include_image.click()
    canvas.evaluate("el => el.scrollIntoView({block:'center'})")
    box = canvas.bounding_box()
    mouse.move(box["x"] + 10, box["y"] + 10)
    mouse.down()
    mouse.move(box["x"] + 100, box["y"] + 60)
    mouse.up()
    masked = canvas.evaluate("el => el.toDataURL()")
    page.locator("#exclude-all").click()
    assert save.is_disabled()
    page.locator("#include-all").click()
    assert canvas.evaluate("el => el.toDataURL()") == masked
    assert len(download(page, tmp)[1]) == 2
    page.locator("#exclude-text").click()
    note, parts = download(page, tmp)
    assert len(parts) == 1 and note.artifacts[0].profile == "screenshot"
    assert page.evaluate("selectionCalls") == 1 and page.evaluate("calls") == 1

    assert page.evaluate("""async () => {
      const {selectedPageText} = await import("./web/selection.js");
      const el = document.createElement("div");
      document.body.append(el);
      el.tabIndex = -1;
      el.focus();
      for (const markup of ["<div contenteditable>Private</div>", "<div data-ufb-private>Private</div>",
                            "<div role=textbox>Private</div>", "<b>OK</b><input><span>OK</span>",
                            "x".repeat(16385)]) {
        el.innerHTML = markup;
        getSelection().selectAllChildren(el);
        if (selectedPageText()) return false;
      }
      el.remove();
      return true;
    }""")
    assert page.locator("textarea").evaluate("""el => {
        const clipboardData = new DataTransfer();
        clipboardData.items.add(new File(["example"], "paste.png", {type:"image/png"}));
        return !el.dispatchEvent(new ClipboardEvent("paste", {
            clipboardData, bubbles:true, cancelable:true,
        }));
    }""")
    page.get_by_role("button", name="Remove paste.png").click()
    page.locator("#files").set_input_files(dict(name="photo.png", mimeType="image/png", buffer=png))
    assert page.locator("#file-list summary").inner_text() == "Media · 1"
    page.get_by_role("button", name="Preview photo.png").click()
    page.locator(".viewer img").wait_for()
    page.keyboard.press("Escape")
    page.get_by_role("button", name="Remove photo.png").click()
    # Drop and picker share file review, routing and the same prepared report.
    page.locator("#exclude-all").click()
    page.evaluate("""() => {
      const transfer = new DataTransfer();
      transfer.items.add(new File(["drop payload"], "sample.txt", {type:"text/plain"}));
      transfer.items.add(new File(["<b>raw</b>"], "sample.html", {type:"text/html"}));
      document.querySelector("textarea").dispatchEvent(new DragEvent("dragover", { dataTransfer: transfer }));
      if (!document.querySelector(".editor[data-file-drag]")) throw Error("No hover feedback");
      const event = new DragEvent("drop", { dataTransfer: transfer, bubbles: true, cancelable: true });
      document.querySelector("textarea").dispatchEvent(event);
      if (document.querySelector(".editor[data-file-drag]")) throw Error("Hover remained");
      if (!event.defaultPrevented) throw Error("Drop not accepted");
    }""")
    page.locator("#file-list pre").wait_for()
    assert page.locator("#file-list pre").inner_text() == "drop payload"
    assert not page.locator("#file-list b").count()
    assert page.locator("#file-list summary").inner_text() == "Files · 2"
    assert page.locator("#file-list small").first.inner_text() == "12 B"
    page.get_by_role("button", name="Remove sample.html").click()
    page.locator("#files").set_input_files(dict(name="empty", mimeType="", buffer=b""))
    page.get_by_text("Choose nonempty files", exact=False).wait_for()
    assert page.locator("#file-list article").count() == 1
    note, parts = download(page, tmp)
    assert len(parts) == 1 and note.artifacts[0].name == "sample.txt"
    assert b"drop payload" in parts.values()
    send.click()
    assert "one whole file" in checks.inner_text()
    checks.get_by_text("Continue").click()
    page.locator("output button[aria-expanded]").wait_for()
    assert submitted[-1] == str(note.id)
    assert "sample.txt" not in page.evaluate("JSON.stringify(localStorage)")
    page.get_by_role("button", name="Remove sample.txt").click()
    assert save.is_disabled()

    # Draft persistence is independent from export history. Skip unresolved
    # suggestions on save, and do not mix in a freshly captured tab on restore.
    page.reload()
    page.locator("#snippet").wait_for()
    message.fill("Private draft")
    subject.fill("Still working")
    more = page.get_by_role("button", name="More actions")
    more.click()
    page.evaluate("window.close = () => window.dismissed = true")
    page.get_by_role("button", name="Save Draft").click()
    page.get_by_text("Draft saved once", exact=False).wait_for()
    assert page.evaluate("window.dismissed")
    message.fill("Unsaved edit")
    # Restore a draft written by a pre-subject client.
    page.evaluate("""() => new Promise((resolve, reject) => {
      const open = indexedDB.open("ufb-popup");
      open.onerror = reject;
      open.onsuccess = () => {
        const transaction = open.result.transaction("drafts", "readwrite");
        transaction.oncomplete = () => { open.result.close(); resolve(); };
        transaction.onabort = reject;
        const store = transaction.objectStore("drafts");
        const read = store.get("current");
        read.onsuccess = () => {
          const draft = read.result;
          draft.title = draft.subject;
          delete draft.subject;
          store.put(read.result, "current");
        };
      };
    })""")
    page.reload()
    page.locator("#snippet").wait_for()
    page.locator("#open").click()
    resume = page.locator("#restore-draft")
    resume.click()
    assert message.input_value() == "Private draft" and subject.input_value() == "Still working"
    assert message.evaluate("el => el === document.activeElement")
    assert send.is_disabled()
    page.locator("#discover").click()
    send.click()
    assert "saved copy" in checks.inner_text() and "https://site.test" in checks.inner_text()
    checks.get_by_text("Cancel").click()
    assert page.locator("#snippet").is_hidden() and canvas.is_hidden()
    assert not download(page, tmp)[1]
    page.reload()
    page.locator("#snippet").wait_for()
    page.locator("#include-all").click()
    page.locator("#pick-video").set_input_files(
        dict(name="clip.webm", mimeType="video/webm", buffer=b"saved movie")
    )
    with page.expect_file_chooser() as chooser:
        page.get_by_role("button", name="Attach files").click()
    chooser.value.set_files(dict(name="details.txt", mimeType="text/plain", buffer=b"saved details"))
    page.locator("#file-list pre").wait_for()
    more.click()
    page.once("dialog", lambda dialog: dialog.accept())
    page.locator("#autosave").check()
    page.keyboard.press("Escape")
    page.get_by_text("Draft autosaved", exact=False).wait_for()
    canvas.evaluate("el => el.scrollIntoView({block:'center'})")
    box = canvas.bounding_box()
    mouse.move(box["x"] + 10, box["y"] + 10)
    mouse.down()
    mouse.move(box["x"] + 100, box["y"] + 60)
    mouse.up()
    masked = canvas.evaluate("el => el.toDataURL()")
    message.fill("Restore this")
    page.get_by_text("Draft autosaved", exact=False).wait_for()
    page.reload()
    page.locator("#open").click()
    resume.click()
    page.get_by_text("Draft restored with autosave", exact=False).wait_for()
    assert message.input_value() == "Restore this"
    assert canvas.evaluate("el => el.toDataURL()") == masked
    note, parts = download(page, tmp)
    assert len(parts) == 4 and b"saved movie" in parts.values() and b"saved details" in parts.values()
    page.get_by_role("button", name="Remove details.txt").click()
    assert b"<i>Selected words</i>" in parts.values()
    page.locator("#exclude-all").click()
    page.get_by_role("button", name="Remove video").click()
    page.get_by_text("Draft autosaved", exact=False).wait_for()
    page.reload()
    page.locator("#open").click()
    resume.click()
    assert not download(page, tmp)[1]
    page.locator("#open").click()
    page.once("dialog", lambda dialog: dialog.accept())
    page.locator("#delete-draft").click()
    resume.wait_for(state="hidden")
    page.reload()
    page.locator("#open").click()
    assert resume.is_hidden()

    page.add_init_script("""
      window.activePage = "http://localhost:8787/";
      window.shared = [];
      chrome.tabs.sendMessage = async (id, msg, options) => {
        if (id !== 1 || options.frameId !== 0) throw Error();
        if (msg.type === "ufb:pending") return "request";
        shared.push(msg);
        return true;
      };
    """)
    page.reload()
    assert page.locator("#sharing").is_hidden()
    include_image.click()
    page.locator("#share").click()
    assert "localhost:8787" in page.locator("#recipient").inner_text()
    assert page.evaluate("shared.length") == 0
    page.keyboard.press("Enter")
    assert page.evaluate("shared") == [{"type": "ufb:share", "token": "request", "png": False}]
    page.reload()
    include_image.click()
    page.locator("#share").click()
    page.locator("#confirm-share").click()
    assert page.evaluate("shared[0].png === document.querySelector('canvas').toDataURL()")
    assert page.locator("#sharing").is_hidden()
    assert "Selected words" not in page.evaluate("JSON.stringify(shared)")
    page.add_init_script("window.activePage = 'chrome://settings/'")
    page.reload()
    page.locator("#capture:enabled").wait_for()
    assert canvas.is_hidden() and page.evaluate("calls") == 0 and page.evaluate("selectionCalls") == 0
    page.add_init_script("window.activePage = 'https://example.test'; window.chrome.extension = {inIncognitoContext:true}")
    page.reload()
    assert page.locator("#remember").is_disabled()
    assert page.locator("#save-draft").is_disabled() and page.locator("#autosave").is_disabled()
    assert page.evaluate("selectionCalls") == 0 and page.evaluate("calls") == 0
    assert not errors, errors
    browser.close()
    print("Popup checks, private selections, masks and offline exports OK")
    if "--installed" in sys.argv:
        installed(p, tmp, executable)
