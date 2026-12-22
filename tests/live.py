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

import httpx
import json
import jsonschema
from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client
from playwright.sync_api import sync_playwright

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ufb.client import Client
from ufb.report import Report, read as read_report
from ufb.sink import Client as NewClient
from ufb.model import VERSION


def save(page):
    """Save a copy of the open draft and read it back."""
    with page.expect_download() as event:
        if page.locator("#more").is_visible():
            page.locator("#more").click()
        page.locator("#export").click()
    return read_report(Path(event.value.path()).read_bytes())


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
    collector = "http://127.0.0.1:57704/feedback"
    dist = Path("dist").resolve()
    posts = []
    errors = []
    page.on("pageerror", lambda err: errors.append(str(err)))

    def fixture(route):
        request = route.request
        if urlparse(request.url).netloc == "127.0.0.1:57704":
            assert request.url == collector
            headers = {
                "Access-Control-Allow-Origin": "https://ufb.brandonbloom.name",
                "Access-Control-Allow-Headers": "Content-Type",
                "Access-Control-Allow-Methods": "POST",
            }
            if request.method == "OPTIONS":
                route.fulfill(status=204, headers=headers)
                return
            posts.append(request)
            if len(posts) == 2:
                route.fulfill(json={"ref": "docs-123"}, headers=headers)
            else:
                route.fulfill(status=503 if len(posts) == 1 else 204, headers=headers)
            return
        path = urlparse(request.url).path.removeprefix("/universal-feedback/")
        file = (dist / path.lstrip("/")).resolve()
        if file.is_relative_to(dist) and file.is_file():
            route.fulfill(path=file)
        else:
            route.abort()

    page.route("**/*", fixture)
    page.goto(pages + "web.html?private=yes#fragment")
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
    details = page.get_by_role("checkbox", name="Include app details", exact=True)
    assert details.is_checked()
    context = page.locator("#app-details").inner_text()
    assert "Web SDK" in context and "UFB Docs 0.1.0" in context
    assert page.locator("#where, #notice").count() == 0
    assert not posts
    page.get_by_role("button", name="Send", exact=True).click()
    page.get_by_text("The receiver answered 503", exact=False).wait_for()
    saved = save(page)
    assert saved.files == {"attachments/notes.txt": b"Dropped notes", "attachments/selection.txt": snippet.encode()}
    assert len(posts) == 1
    page.get_by_role("button", name="Retry delivery").click()
    assert page.locator("#details").inner_text() == "#45"
    page.locator("#details").click()
    assert page.locator("#reference code").inner_text() == "docs-123"
    page.get_by_role("button", name="Done").click()
    assert len(posts) == 2
    for request in posts:
        assert request.method == "POST"
        assert "referer" not in request.headers and "cookie" not in request.headers
        body = request.post_data_buffer
        assert b"private=yes" not in body and b"fragment" not in body
        sent = read_report(body)
        assert sent.dumps() == saved.dumps() and sent.files == saved.files
    assert saved.message == "Synthetic docs feedback"
    assert saved.fields["subject"] == "Clarify the example" and saved.fields["app"] == "UFB Docs"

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
        assert list(save(page).files) == ["attachments/screenshot.png"]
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
    evidence = save(page).files["data/annotations.json"]
    assert b"Suggested heading" in evidence and b"private=yes" not in evidence
    jsonschema.validate(json.loads(evidence), json.loads(Path("spec/annotations.schema.json").read_text()))
    # Clearing the grouped control must also change a draft that was already saved.
    details.uncheck()
    page.get_by_role("button", name="Send", exact=True).click()
    confirmation = page.get_by_role("dialog", name="Feedback sent", exact=True)
    confirmation.wait_for()
    assert confirmation.locator("#details").inner_text() == "#46"
    assert not confirmation.locator("#reference").is_visible()
    confirmation.wait_for(state="hidden", timeout=6000)
    assert button.is_enabled() and button.evaluate("el => document.activeElement === el")
    report = read_report(posts[-1].post_data_buffer)
    assert len(posts) == 3 and list(report.files) == ["data/annotations.json"]
    assert not {"app", "version", "page"}.intersection(report.fields)

    page.goto("https://www.brandonbloom.name/universal-feedback/start.html")
    button.click()
    assert page.get_by_role("button", name="Send", exact=True).count() == 0

    page.goto("https://other.test/universal-feedback/start.html")
    button.click()
    assert page.get_by_role("button", name="Send", exact=True).count() == 0
    page.get_by_label("Message", exact=True).fill("Local only")
    details.uncheck()
    report = save(page)
    assert report.message == "Local only" and set(report.fields) == {"ufb", "id"}
    assert len(posts) == 3 and not errors, errors
    page.close()


def web(base):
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
        report = save(page)
        assert len(report.files) == 3 and not any(b"private sample" in data for data in report.files.values())
        assert report.message == "Browser note [removed] sample"
        assert not {"app", "component"}.intersection(report.fields)
        assert report.files["attachments/big.txt"].startswith(b"[removed] sample")
        for name in ("breadcrumbs", "page-outline"):
            jsonschema.validate(
                json.loads(report.files[f"data/{name}.json"]),
                json.loads(Path(f"spec/{name}.schema.json").read_text()),
            )

        page.get_by_role("button", name="Send", exact=True).click()
        try:
            page.locator("#details").click()
            assert page.locator("#reference code").inner_text() == "#1"
            page.get_by_text("Done", exact=True).click()
        except Exception:
            print(page.locator("output").inner_text(), errors)
            raise
        page.get_by_text("Sent →").click()
        card = page.locator("article").first
        card.get_by_label("Add a note").fill("Another thought")
        card.get_by_text("Send note").click()
        page.get_by_text("Another thought").wait_for()
        with NewClient() as client:
            site = client.find(base)
            again = client.send(site, report)
            (tracked,) = client.reports(site["tracker"]["reports"])
            assert again["ref"] == "#1" and tracked["id"] == report.fields["id"]
            page.once("dialog", lambda dialog: dialog.accept())
            card.get_by_role("button", name="Remove report").click()
            page.get_by_text("Removed. Copies elsewhere", exact=False).wait_for()
            assert not list(client.reports(site["tracker"]["reports"]))
        assert not errors, errors
        browser.close()
        print(
            "Docs, demo, notes, removal, mobile layout OK"
        )


def local_address():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    return port, f"http://127.0.0.1:{port}"


def new_format(tmp):
    """Run the CLI, the MCP server and the SDKs against the Go sink."""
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
        subprocess.run(
            ["swift", "test", "--disable-sandbox", "--filter", "SiteTests.testLiveSink"],
            cwd="swift", env=dict(os.environ, UFB_TEST_SINK=base), check=True,
        )
        print("Go CLI, MCP server, Python and Swift SDKs with the new format OK")
    finally:
        proc.terminate()
        proc.wait(timeout=10)


def run(tmp, use_go=False):
    port, base = local_address()
    env = dict(os.environ, UFB_DB=str(tmp / "test.db"), UFB_TEST_URL=base)
    proc = subprocess.Popen(
        ["bin/ufb", "serve", "-port", str(port), "-db", str(tmp / "go.db"), "-dir", str(tmp / "reports")]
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
            assert http.get(base + "/ufb/submissions", headers={"Origin": "https://example.test"}).status_code == 403
        subprocess.run(
            ["swift", "test", "--disable-sandbox"], cwd="swift", env=env, check=True
        )
        assert any(
            i["manifest"]["app"] == "Swift" for i in Client(base).request("history")
        )
        if use_go:
            web(base)
    finally:
        proc.terminate()
        proc.wait(timeout=10)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as root:
        new_format(Path(root))
        run(Path(root))
        run(Path(root), use_go=True)
