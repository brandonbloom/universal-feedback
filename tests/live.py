"""Real loopback test. Never points at the developer's inbox."""

import asyncio
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from urllib.parse import urlparse
from zipfile import ZipFile

import httpx
import json
import jsonschema
import yaml
from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client
from playwright.sync_api import sync_playwright

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ufb.archive import unpack
from ufb.client import Client
from ufb.report import Report, read as read_report
from ufb.sink import Client as NewClient
from ufb.model import MANIFEST_SCHEMA, VERSION


def save_bundle(page):
    if page.locator("#more").is_visible():
        page.locator("#more").click()
    page.locator("#export").click()


async def agent(base):
    args = StdioServerParameters(
        command="bin/ufb", args=["mcp", "-receiver", base]
    )
    async with (
        stdio_client(args) as (receive, send),
        ClientSession(receive, send) as session,
    ):
        await session.initialize()
        result = await session.call_tool("draft_feedback", {"message": "Agent note"})
        assert not result.isError, result
        key = result.structuredContent["draft_id"]
        assert result.structuredContent["destination"]["send"] == base + "/feedback"
        preview = await session.call_tool("review_feedback", {"draft_id": key})
        assert preview.structuredContent == result.structuredContent
        exported = await session.call_tool("export_feedback", {"draft_id": key})
        assert exported.structuredContent["filename"] == key + ".ufb"
        result = await session.call_tool("send_feedback", {"draft_id": key})
        assert result.structuredContent["id"] == key
        result = await session.call_tool("read_feedback", {"id": key})
        assert result.structuredContent["messageCount"] == 0
        print("MCP draft, send, read OK")


def docs_feedback(browser):
    """Use local fixtures for both the hosted docs and the collector."""
    page = browser.new_page()
    page.set_default_timeout(5000)
    pages = "https://ufb.brandonbloom.name/"
    collector = "http://127.0.0.1:57704/ufb/form"
    dist = Path("dist").resolve()
    posts = []
    errors = []
    page.on("pageerror", lambda err: errors.append(str(err)))

    def fixture(route):
        request = route.request
        if urlparse(request.url).netloc == "127.0.0.1:57704":
            assert request.url == collector
            headers = {
                "Access-Control-Allow-Origin": pages.rstrip("/"),
                "Access-Control-Allow-Headers": "Idempotency-Key",
                "Access-Control-Allow-Methods": "POST",
            }
            if request.method == "OPTIONS":
                route.fulfill(status=204, headers=headers)
                return
            posts.append(request)
            if len(posts) == 2:
                route.fulfill(json={"id": "docs-123"}, headers=headers)
            else:
                route.fulfill(status=503 if len(posts) == 1 else 204, headers=headers)
            return
        path = urlparse(request.url).path.removeprefix("/universal-feedback/")
        file = (dist / path.removeprefix("/universal-feedback-other/").lstrip("/")).resolve()
        if file.is_relative_to(dist) and file.is_file():
            route.fulfill(path=file)
        else:
            route.abort()

    page.route("**/*", fixture)
    page.goto(pages + "builder.html?private=yes#fragment")
    page.evaluate("sessionStorage.setItem('ufb.sentCount', '44')")
    button = page.get_by_role("button", name="Feedback", exact=True)
    for width in (1280, 621, 480, 416, 390, 371, 320):
        page.set_viewport_size({"width": width, "height": 800})
        assert page.locator("header").bounding_box()["height"] < 80, width
        assert page.evaluate("document.documentElement.scrollWidth <= innerWidth"), width
    snippet = page.locator(".copy h1").evaluate("""node => {
        getSelection().selectAllChildren(node);
        return getSelection().toString();
    }""")
    button.click()
    assert page.locator("#suggestions .quote").inner_text() == snippet
    page.get_by_role("button", name="Include Selected text").click()
    message = page.get_by_label("Message", exact=True)
    message.fill("Synthetic docs feedback")
    message.drop({"files": [
        {"name": "notes.txt", "mimeType": "text/plain", "buffer": b"Dropped notes"},
        {"name": "remove.txt", "mimeType": "text/plain", "buffer": b"Leave this out"},
    ]})
    page.get_by_role("button", name="Remove remove.txt", exact=True).click()
    assert message.input_value() == "Synthetic docs feedback"
    page.locator("#add-subject").click()
    page.get_by_label("Subject (optional)").fill("Clarify the example")
    details = page.get_by_role("checkbox", name="Include page details", exact=True)
    assert details.is_checked()
    assert page.get_by_role("checkbox", name="Include reporting app").count() == 0
    context = page.locator("#page-details").inner_text()
    assert "Report builder" in context and "UFB Docs 0.1.0" in context
    assert page.locator("#where, #notice").count() == 0
    assert not posts
    page.get_by_role("button", name="Send", exact=True).click()
    page.get_by_text("Delivery was not confirmed", exact=False).wait_for()
    with page.expect_download() as export:
        save_bundle(page)
    with ZipFile(export.value.path()) as archive:
        saved = yaml.safe_load(archive.read("feedback.yaml"))
        assert len(saved["artifacts"]) == 2
        assert {
            part["name"]: archive.read("artifacts/" + part["id"])
            for part in saved["artifacts"]
        } == {"notes.txt": b"Dropped notes", "selection.txt": snippet.encode()}
    assert len(posts) == 1
    page.get_by_role("button", name="Retry delivery").click()
    assert page.locator("#details").inner_text() == "#45"
    page.locator("#details").click()
    assert page.locator("#reference code").inner_text() == "docs-123"
    page.get_by_role("button", name="Done").click()
    assert len(posts) == 2
    for request in posts:
        assert request.method == "POST"
        assert request.headers["idempotency-key"] == saved["id"]
        assert "referer" not in request.headers and "cookie" not in request.headers
        body = request.post_data_buffer
        assert b'filename="selection.txt"' in body and snippet.encode() in body
        assert body.count(b'filename="notes.txt"') == 1 and b"Dropped notes" in body
        assert b"remove.txt" not in body and b"Leave this out" not in body
        for value in [b"Synthetic docs feedback", b"Clarify the example", b"Report builder", b"UFB Docs"]:
            assert value in body
        assert b"private=yes" not in body and b"fragment" not in body

    page.evaluate("getSelection().removeAllRanges()")
    if page.locator("#site-feedback[data-bridge]").count():
        # An opt-in toolbar share is the only path from the bridge to a file.
        page.evaluate("""() => {
            window.shares = 0;
            addEventListener("message", ({data}) => {
              const {id, ufb} = data;
              if (ufb === "ufb:probe") postMessage({id, ufb: ufb + ":reply", value: true}, location.origin);
              if (ufb === "ufb:screenshot") {
                window.shares++;
                const value = document.createElement("canvas").toDataURL();
                postMessage({id, ufb: ufb + ":reply", value}, location.origin);
              }
            });
        }""")
        button.click()
        assert page.evaluate("shares") == 0
        page.locator("#tab:not([hidden])").wait_for(state="attached")
        page.locator("#add-tool").click()
        page.get_by_role("button", name="Add tab screenshot").click()
        page.get_by_role("button", name="Actions for screenshot.png").wait_for()
        assert page.evaluate("shares") == 1
        with page.expect_download() as export:
            save_bundle(page)
        with ZipFile(export.value.path()) as archive:
            screenshot, = yaml.safe_load(archive.read("feedback.yaml"))["artifacts"]
            assert screenshot["profile"] == "screenshot"
        assert len(posts) == 2

    page.goto(pages + "start.html?private=yes#fragment")
    page.set_viewport_size({"width": 1180, "height": 860})
    button.click()
    page.locator("#annotate").click()
    overlay = page.locator("ufb-visual-feedback")
    overlay.locator("#surface").wait_for()
    heading = page.locator(".copy h1")
    box = heading.bounding_box()
    page.mouse.click(box["x"] + 15, box["y"] + box["height"] / 2)
    overlay.locator("#note").fill("Make the heading clearer")
    overlay.locator("#replacement").fill("Suggested heading")
    overlay.locator("#save").click()
    overlay.locator("#done").click()
    assert "Suggested heading" in page.locator("#annotations li").inner_text()
    assert heading.inner_text() == "Introduction"
    with page.expect_download() as export:
        save_bundle(page)
    with ZipFile(export.value.path()) as archive:
        item, = yaml.safe_load(archive.read("feedback.yaml"))["artifacts"]
        assert item["profile"] == "annotations"
        evidence = archive.read("artifacts/" + item["id"])
        assert b"Suggested heading" in evidence and b"private=yes" not in evidence
        jsonschema.validate(json.loads(evidence), json.loads(Path(f"spec/{VERSION}/annotations.schema.json").read_text()))
    # Clearing the grouped control must also invalidate an already exported draft.
    details.uncheck()
    page.get_by_role("button", name="Send", exact=True).click()
    confirmation = page.get_by_role("dialog", name="Feedback sent", exact=True)
    confirmation.wait_for()
    assert confirmation.locator("#details").inner_text() == "#46"
    assert not confirmation.locator("#reference").is_visible()
    confirmation.wait_for(state="hidden", timeout=6000)
    assert button.is_enabled() and button.evaluate("el => document.activeElement === el")
    assert len(posts) == 3 and b'filename="annotations.json"' in posts[-1].post_data_buffer
    for field in (b"app", b"component", b"reportingApp", b"reportingAppVersion"):
        assert b'name="' + field + b'"' not in posts[-1].post_data_buffer

    page.goto("https://www.brandonbloom.name/universal-feedback-other/start.html")
    button.click()
    assert page.get_by_role("button", name="Send", exact=True).count() == 0

    page.goto("https://other.test/universal-feedback/start.html")
    button.click()
    assert page.get_by_role("button", name="Send", exact=True).count() == 0
    page.get_by_label("Message", exact=True).fill("Local only")
    details.uncheck()
    with page.expect_download() as export:
        save_bundle(page)
    with ZipFile(export.value.path()) as archive:
        manifest = yaml.safe_load(archive.read("feedback.yaml"))
        assert manifest["$schema"] == MANIFEST_SCHEMA and "ufb" not in manifest
        assert manifest["message"] == "Local only"
        assert not {"app", "component", "reportingApp", "reportingAppVersion"}.intersection(manifest)
    assert len(posts) == 3 and not errors, errors
    page.close()


def web(base, tmp):
    with sync_playwright() as p:
        browser = p.chromium.launch(
            executable_path=os.getenv("CHROMIUM") or shutil.which("chromium")
        )
        docs_feedback(browser)
        page = browser.new_page(viewport={"width": 1320, "height": 940})
        page.set_default_timeout(12000)
        errors = []
        page.on("pageerror", lambda error: errors.append(str(error)))
        page.goto(base)
        if os.getenv("UFB_SCREENSHOTS"):
            page.screenshot(path="/tmp/ufb-home.png", full_page=True)
        for width in (1320, 390):
            page.set_viewport_size({"width": width, "height": 900})
            for doc in Path("dist").glob("*.html"):
                page.goto(base + "/" + doc.name, wait_until="load")
                assert page.evaluate(
                    "document.documentElement.scrollWidth <= innerWidth"
                ), (doc, width)
        for width in (1280, 390, 320):
            page.set_viewport_size({"width": width, "height": 760})
            page.goto(base + "/macos.html")
            toggle = page.get_by_role("button", name="Docs", exact=True)
            assert (
                page.locator(".brand").bounding_box()["y"]
                < toggle.bounding_box()["y"] + 10
            )
            assert page.locator("header").bounding_box()["height"] < 80
            toggle.press("Enter")
            menu = page.locator("#docs-menu")
            assert menu.is_visible()
            groups = menu.locator(".topic")
            assert groups.count() == 6
            assert groups.filter(has_text="Contributors").get_by_text("Storybook").count() == 1
            assert groups.filter(has_text="macOS app").get_by_text("Storybook").count() == 0
            assert menu.locator("[aria-current]").inner_text() == "macOS app"
            assert menu.evaluate("e => e.scrollWidth <= e.clientWidth")
            page.keyboard.press("Escape")
            assert not menu.is_visible()
            toggle.click()
            menu.get_by_role("link", name="Go SDK").click()
            page.wait_for_url(base + "/go.html")
            if width > 830:
                assert page.locator(".sidebar [aria-current]").inner_text() == "Go SDK"
        page.set_viewport_size({"width": 390, "height": 900})
        for guide, title, text in [
            ("swift", "DocC", "Prepare feedback in a Swift app"),
            ("web", "JSDoc", "client"),
            ("go", "Go documentation", "func OpenBundle"),
        ]:
            page.goto(base + "/" + guide + ".html")
            link = page.get_by_role("link", name=title + " →")
            if link.count():
                link.click()
                page.get_by_text(text).first.wait_for()
        page.goto(base + "/delivery.html")
        page.locator("summary").filter(
            has_text="POST /ufb/submissions · Submit"
        ).click()
        page.get_by_role("link", name="Manifest", exact=True).first.click()
        assert page.url.endswith("#schema-Manifest")
        page.goto(base + "/registry.html")
        page.get_by_role("searchbox").fill("Swift SDK")
        assert page.locator("article:visible").count() == 1
        page.goto(base + "/demo.html")
        page.get_by_label("New task").fill("private sample")
        page.get_by_role("button", name="Add", exact=True).click()
        assert not page.evaluate(
            "performance.getEntriesByType('resource').some(r=>r.name.endsWith('composer.js'))"
        )
        page.get_by_text("Send feedback", exact=True).click()
        page.get_by_label("Message", exact=True).fill("Browser note sam sample")
        page.locator("#add-tool").click()
        page.get_by_role("button", name="Include Activity log").click()
        page.locator("#add-tool").click()
        page.get_by_text("+ Page outline").click()
        page.locator("input[type=file]").set_input_files(
            {
                "name": "big.txt",
                "mimeType": "text/plain",
                "buffer": b"sam sample token=synthetic\n" + b"x" * 1100000,
            }
        )
        page.locator("#privacy summary").click()
        page.get_by_label("Identifier to remove").fill("sam")
        page.get_by_role("button", name="Preview scrub").click()
        page.get_by_role("button", name="Apply changes").click()
        page.get_by_text("2 matches replaced locally", exact=False).wait_for()
        if os.getenv("UFB_SCREENSHOTS"):
            page.screenshot(path="/tmp/ufb-composer.png")
        with page.expect_download() as event:
            save_bundle(page)
        path = tmp / "web.ufb"
        event.value.save_as(path)
        m, parts = unpack(path)
        assert len(parts) == 4 and all(
            b"private sample" not in part for part in parts.values()
        )
        assert m.message == "Browser note [removed] sample"
        assert m.app is None and m.component is None
        assert any(data.startswith(b"[removed] sample") for data in parts.values())
        log = next(a for a in m.artifacts if a.profile == "breadcrumbs")
        jsonschema.validate(
            json.loads(parts[log.id]),
            json.loads(Path("spec/breadcrumbs.schema.json").read_text()),
        )
        outline = next(a for a in m.artifacts if a.profile == "page-outline")
        jsonschema.validate(
            json.loads(parts[outline.id]),
            json.loads(Path("spec/page-outline.schema.json").read_text()),
        )
        client = Client(base)
        # MCP uses its own sink. Count only the report added by this browser.
        before = len(client.request("history"))

        page.get_by_role("button", name="Send", exact=True).click()
        try:
            page.locator("#details").click()
            assert page.locator("#reference code").inner_text() == str(m.id)[:8]
            page.get_by_text("Done", exact=True).click()
        except Exception:
            print(page.locator("output").inner_text(), errors)
            raise
        receipt = client.send(m, parts)
        assert client.send(m, parts) == receipt
        page.get_by_text("Sent →").click()
        page.locator("article").first.get_by_label("Add a note").fill("Another thought")
        page.locator("article").first.get_by_text("Append").click()
        page.get_by_text("Another thought").wait_for()
        subprocess.run(
            [sys.executable, "-m", "ufb", "send", path], env=dict(os.environ, UFB_URL=base), check=True
        )
        assert len(client.request("history")) == before + 1
        assert all(
            t["complete"] for r in client.request("history") for t in r["transfers"]
        )
        card = page.locator("article").first
        card.get_by_role("button", name="Check privacy").click()
        card.get_by_text("Attachment 3 · Possible credential").wait_for()
        assert "synthetic" not in card.inner_text()
        page.once("dialog", lambda dialog: dialog.accept())
        card.get_by_role("button", name="Remove entire submission").click()
        page.get_by_text("Removed from the local inbox.", exact=False).wait_for()
        assert len(client.request("history")) == before
        assert not errors, errors
        browser.close()
        print(
            "Browser, CLI-compatible ZIP, multi-chunk upload, notes, mobile layout OK"
        )


def local_address():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    return port, f"http://127.0.0.1:{port}"


def new_format(tmp):
    """Run the Go CLI and MCP server against the Go sink."""
    port, base = local_address()
    proc = subprocess.Popen(
        ["bin/ufb", "sink", "-tracker", "-port", str(port), "-dir", str(tmp / "feedback")]
    )
    try:
        with httpx.Client(trust_env=False, transport=httpx.HTTPTransport(retries=8)) as http:
            assert http.get(base + "/.well-known/ufb.json").is_success
        asyncio.run(agent(base))
        bundle = tmp / "go.ufb"
        subprocess.run(
            ["bin/ufb", "pack", "-message", "File from Go", "-system", bundle], check=True
        )
        ufb = lambda *args: json.loads(
            subprocess.run(
                ["bin/ufb", *args], env=dict(os.environ, UFB_URL=base), check=True, stdout=subprocess.PIPE
            ).stdout
        )
        sent = ufb("send", bundle)
        assert ufb("send", bundle) == sent
        subprocess.run(["bin/ufb", "reply", sent["report"], "-"], input=b"More", check=True)
        assert [m["text"] for m in ufb("read", sent["report"])["messages"]] == ["More"]
        assert len(ufb("reports")) == 2
        with NewClient() as client:
            site = client.find(base)
            report = Report.new("File from Python", subject="Interchange")
            report.attach("Größe #1.txt", b"abc")
            answer = client.send(site, report)
            assert client.send(site, report) == answer and not answer["missing"]
            client.reply(answer["report"], Report.new("More"))
            tracked = client.read(answer["report"])
            assert [m["text"] for m in tracked["messages"]] == ["More"]
            assert len(list(client.reports(site["tracker"]["reports"]))) == 3
            with httpx.Client(trust_env=False) as http:
                copy = read_report(http.get(tracked["bundle"]).content)
            assert copy.files == report.files and copy.dumps() == report.dumps()
            client.remove(answer["report"])
        print("Go CLI, MCP server and Python SDK with the new format OK")
    finally:
        proc.terminate()
        proc.wait(timeout=10)


def run(tmp, use_go=False):
    port, base = local_address()
    env = dict(os.environ, UFB_DB=str(tmp / "test.db"), UFB_TEST_URL=base)
    proc = subprocess.Popen(
        ["bin/ufb", "serve", "-port", str(port), "-db", str(tmp / "go.db")]
        if use_go
        else [
            sys.executable,
            "-m",
            "uvicorn",
            "ufb.server:local",
            "--factory",
            "--port",
            str(port),
            "--no-access-log",
        ],
        env=env,
    )
    try:
        with httpx.Client(trust_env=False) as http:
            for _ in range(100):
                try:
                    if http.get(base + "/ufb").is_success:
                        break
                except httpx.ConnectError:
                    time.sleep(0.1)
            else:
                raise RuntimeError("Receiver startup failed")
            site = http.get(base + "/.well-known/ufb.json", headers={"Origin": "https://example.test"})
            assert site.headers["access-control-allow-origin"] == "*"
            jsonschema.validate(site.json(), json.loads(Path("spec", VERSION, "destination.schema.json").read_text()))
            methods = {entry["method"] for entry in site.json()["delivery"]}
            assert methods == ({"form", "resumable"} if use_go else {"resumable"})
            assert http.get(base + "/ufb/submissions", headers={"Origin": "https://example.test"}).status_code == 403
        subprocess.run(
            ["swift", "test", "--disable-sandbox"], cwd="swift", env=env, check=True
        )
        assert any(
            i["manifest"]["app"] == "Swift" for i in Client(base).request("history")
        )
        web(base, tmp)
    finally:
        proc.terminate()
        proc.wait(timeout=10)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as root:
        new_format(Path(root))
        run(Path(root))
        run(Path(root), use_go=True)
