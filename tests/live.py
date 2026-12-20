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

import httpx
from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client
from playwright.sync_api import sync_playwright

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ufb.archive import unpack
from ufb.client import Client


async def agent(base):
    args = StdioServerParameters(
        command=sys.executable, args=["-m", "ufb", "--receiver", base, "mcp"]
    )
    async with (
        stdio_client(args) as (receive, send),
        ClientSession(receive, send) as session,
    ):
        await session.initialize()
        result = await session.call_tool("draft_feedback", {"message": "Agent note"})
        assert not result.isError, result
        key = result.structuredContent["manifest"]["id"]
        result = await session.call_tool("send_feedback", {"draft_id": key})
        assert result.structuredContent["id"] == key
        result = await session.call_tool("read_feedback", {"id": key})
        assert result.structuredContent["manifest"]["message"] == "Agent note"
        print("MCP draft, send, read OK")


def web(base, tmp):
    with sync_playwright() as p:
        browser = p.chromium.launch(
            executable_path=os.getenv("CHROMIUM") or shutil.which("chromium")
        )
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
                page.goto(base + "/" + doc.name, wait_until="domcontentloaded")
                assert page.evaluate(
                    "document.documentElement.scrollWidth <= innerWidth"
                ), (doc, width)
        page.goto(base + "/registry.html")
        page.get_by_role("searchbox").fill("Swift")
        assert page.locator("article:visible").count() == 1
        page.goto(base + "/demo.html")
        page.get_by_label("New task").fill("private sample")
        page.get_by_role("button", name="Add", exact=True).click()
        assert not page.evaluate(
            "performance.getEntriesByType('resource').some(r=>r.name.endsWith('composer.js'))"
        )
        page.get_by_text("Send feedback", exact=True).click()
        page.get_by_label("Message", exact=True).fill("Browser note")
        page.locator("summary").click()
        page.get_by_text("+ Activity log").click()
        page.get_by_text("+ Page outline").click()
        page.locator("input[type=file]").set_input_files(
            {"name": "big.txt", "mimeType": "text/plain", "buffer": b"x" * 1100000}
        )
        if os.getenv("UFB_SCREENSHOTS"):
            page.screenshot(path="/tmp/ufb-composer.png")
        with page.expect_download() as event:
            page.get_by_role("button", name="Save bundle").click()
        path = tmp / "web.ufb"
        event.value.save_as(path)
        m, parts = unpack(path)
        assert len(parts) == 3 and all(
            b"private sample" not in part for part in parts.values()
        )
        client = Client(base)

        page.get_by_role("button", name="Send", exact=True).click()
        try:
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
        assert len(client.request("history")) == 3
        assert all(
            t["complete"] for r in client.request("history") for t in r["transfers"]
        )
        assert not errors, errors
        browser.close()
        print(
            "Browser, CLI-compatible ZIP, multi-chunk upload, notes, mobile layout OK"
        )


def run(tmp):
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    base = f"http://127.0.0.1:{port}"
    env = dict(os.environ, UFB_DB=str(tmp / "test.db"), UFB_TEST_URL=base)
    proc = subprocess.Popen(
        [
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
        asyncio.run(agent(base))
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
        run(Path(root))
