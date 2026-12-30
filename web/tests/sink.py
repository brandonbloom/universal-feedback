"""Send reports from a real browser page to the Go sink on another origin."""

import json
import os
import socket
import subprocess
import tempfile
import threading
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import httpx
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[2]

SCRIPT = """async (address) => {
  const { writeReport, readReport, packReport } = await import("/web/report.js");
  const { findSite, sendReport } = await import("/web/sink.js");
  const site = await findSite(address);
  const video = new Uint8Array(3 * 1024 * 1024).fill(7);
  const shot = new File(["pixels"], "Screenshot #1.png", { type: "image/png" });
  const report = await writeReport({
    message: ["First.", { file: shot }, "Then this. 📷"],
    fields: { subject: "Order: \\"lost\\"", app: "Little List", version: "2.40" },
    files: [new File([video], "movie.mov"), shot],
  });
  const first = await sendReport(site, report);
  const again = await sendReport(site, report);
  const note = await sendReport(site, await writeReport({ message: "Just words" }));
  const parsers = () => performance.getEntriesByType("resource").filter(({ name }) => name.includes("js-yaml")).length;
  const early = parsers();
  const copy = await readReport(await packReport(report));
  return { early, site, first, again, note, same: copy.markdown === report.markdown, markdown: report.markdown,
    compressed: (await readReport(new Blob([Uint8Array.fromBase64(ZIPPED)]))).message };
}"""


def zipped():
    import base64
    import io
    import zipfile

    out = io.BytesIO()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("report/feedback.md", "Zipped by hand " * 50)
    return base64.b64encode(out.getvalue()).decode()


class Quiet(SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


with tempfile.TemporaryDirectory() as tmp:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    ufb = str(Path(tmp, "ufb"))
    subprocess.run(["go", "build", "-o", ufb, "./cmd/ufb-server"], cwd=ROOT, check=True)
    base = f"http://127.0.0.1:{port}"
    sink = subprocess.Popen(
        [ufb, "sink", "--tracker", "--any-origin", "--max-bytes", str(1 << 20), "--port", str(port), "--dir", tmp + "/feedback"]
    )
    pages = ThreadingHTTPServer(("127.0.0.1", 0), partial(Quiet, directory=ROOT))
    threading.Thread(target=pages.serve_forever, daemon=True).start()
    try:
        with httpx.Client(trust_env=False, transport=httpx.HTTPTransport(retries=8)) as http:
            http.get(base + "/.well-known/ufb.json").raise_for_status()
            with sync_playwright() as p:
                browser = p.chromium.launch(executable_path=os.getenv("CHROMIUM"))
                page = browser.new_page()
                page.goto(f"http://127.0.0.1:{pages.server_port}/web/tests/")
                result = page.evaluate(SCRIPT.replace("ZIPPED", json.dumps(zipped())), base)
                browser.close()
            assert result["early"] == 0, "Sending loaded the YAML parser"
            assert result["same"] and result["compressed"].startswith("Zipped by hand")
            assert result["first"]["ref"] == "#1" and result["note"]["ref"] == "#2", result
            assert result["first"] == result["again"] and result["first"]["missing"] == []
            report = http.get(result["first"]["report"]).json()
            assert report["subject"] == 'Order: "lost"'
            assert "missing" not in report
            Path(tmp, "sent.ufb").write_bytes(http.get(report["bundle"]).content)
        view = json.loads(subprocess.check_output([ufb, "inspect", tmp + "/sent.ufb"]))
        assert view["message"] == "First.\n\n![Screenshot #1.png](<attachments/Screenshot %231.png>)\n\nThen this. 📷"
        assert view["fields"]["version"] == "2.40"
        assert [(f["path"], f["size"]) for f in view["files"]] == [
            ("attachments/Screenshot #1.png", 6), ("attachments/movie.mov", 3 << 20)
        ]
        print("Browser reports reach the Go sink, with large files following")
    finally:
        pages.shutdown()
        sink.terminate()
        sink.wait(timeout=10)
