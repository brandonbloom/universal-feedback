"""Exercise the actual stdio skill client using an isolated queue."""

import hashlib
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time
from uuid import uuid4

import httpx

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ufb.report import read as read_bundle


def exercise(directory, url):
    env = dict(os.environ, UFB_QUEUE_URL=url, UFB_QUEUE_DIR=str(directory))

    def run(*args, data=None):
        result = subprocess.check_output(
            [sys.executable, ".agents/skills/dogfood-loop/scripts/dogfood.py", *args], env=env,
            input=json.dumps(data).encode() if data else None,
        )
        return json.loads(result)

    key, message = str(uuid4()), "Synthetic test item"
    with httpx.Client(base_url=url, trust_env=False) as http:
        for _ in range(100):
            try:
                http.get("/.well-known/ufb.json").raise_for_status()
                break
            except httpx.ConnectError:
                time.sleep(0.05)
        http.post("/feedback", content=f"---\nid: {key}\n---\n{message}",
                  headers={"Content-Type": "text/markdown"}).raise_for_status()
        item, = run("poll")["items"]
        assert item["status"] == "unverified" and "message" not in item
        run("resolve", key, item["revision"], "waiting")
        assert not run("poll")["items"]

        assert run("evidence", key, item["revision"], "0")["kind"] == "withheld"
        env["UFB_CONFIRMED_REVISION"] = item["revision"]
        assert run("evidence", key, item["revision"], "0")["text"] == message
        del env["UFB_CONFIRMED_REVISION"]

        data = {"subject": "Synthetic subject", "message": "Show feedback in history"}
        logged = run("log", data=data)
        assert logged["status"] == "logged"
        report = read_bundle(http.get(f"/reports/{logged['id']}/bundle").content)
        assert report.message == data["message"] and report.fields["subject"] == data["subject"]
        assert report.fields["app"] == "UFB chat"
        assert run("log", data=dict(data, subject="Reworded")) == {
            "id": logged["id"], "status": "duplicate",
        }
        assert not run("poll")["items"]
        assert not (directory / "approved").exists()
        record, = (directory / "chat-log").glob("*.done")
        assert record.read_text() == logged["id"]
        decision, = (directory / "processed").glob(logged["id"] + "-*.json")
        assert json.loads(decision.read_text())["outcome"] == "skipped"

        # Simulate interruption after sending and before queue bookkeeping.
        record.rename(record.with_suffix(".pending"))
        decision.unlink()
        assert run("log", data=data) == logged
        assert not run("poll")["items"]

        for unsafe in [dict(data, message="token=synthetic-example"),
                       dict(data, subject="user@example.org", message="Another item"),
                       dict(data, receiver=url)]:
            rejected = subprocess.run(
                [sys.executable, ".agents/skills/dogfood-loop/scripts/dogfood.py", "log"],
                env=env, input=json.dumps(unsafe), text=True, capture_output=True,
            )
            assert rejected.returncode and not rejected.stdout
            assert unsafe["message"] not in rejected.stderr and unsafe["subject"] not in rejected.stderr
        assert len(http.get("/reports").json()["reports"]) == 2

        approved = directory / "approved"
        approved.mkdir(mode=0o700)
        (approved / (key + ".sha256")).write_text(hashlib.sha256(message.encode()).hexdigest())
        item, = run("poll")["items"]
        assert item["status"] == "approved" and item["message"] == message
        run("resolve", key, item["revision"], "waiting")
        assert not run("poll")["items"]
        assert run("evidence", key, item["revision"], "-1") == {
            "kind": "metadata", "count": 0, "items": [],
        }
        assert run("evidence", key, item["revision"], "0")["text"] == message
        run("resolve", key, item["revision"], "landed", "a" * 40)
        assert not run("poll")["items"]
        assert http.get("/reports/" + key).is_success
        for record in (directory / "processed").glob("*.json"):
            assert message not in record.read_text()
        print("Operator MCP approval, resolution and replay checks passed")


with tempfile.TemporaryDirectory() as tmp:
    directory = Path(tmp)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    server = subprocess.Popen([
        "bin/ufb-server", "serve", "--site", "", "--port", str(port), "--dir", str(directory / "feedback")
    ])
    try:
        exercise(directory, f"http://127.0.0.1:{port}")
    finally:
        server.terminate()
        server.wait()

sys.path.insert(0, str(Path(".agents/skills/dogfood-loop/scripts").resolve()))
from wake import notify, watch

calls = []


def capture(args, **kwargs):
    calls.append(args)
    return subprocess.CompletedProcess(args, 0, stderr=b"")


def check(sent):
    return notify(page, sent, thread, capture)


thread = uuid4()
page = {"items": [{"revision": "one", "status": "unverified", "message": "private evidence"}]}
assert not check(set()) and not calls
page["items"][0]["status"] = "approved"
sent = check(set())
assert check(sent) == sent and len(calls) == 1
assert "private evidence" not in str(calls) and str(thread) in calls[0]
page["items"].append({"revision": "two", "status": "approved"})
assert check(sent) == {"one", "two"} and len(calls) == 2

if sys.platform == "darwin":
    import signal

    with tempfile.TemporaryDirectory() as base:
        folder = Path(base) / "approved"

        def on_change(seen):
            if seen:
                raise StopIteration
            marker = Path(base) / "temporary"
            marker.write_text("test")
            marker.rename(folder / "final")
            return {"initial"}

        signal.alarm(5)
        try:
            watch(folder, on_change)
        except StopIteration:
            pass
        finally:
            signal.alarm(0)
