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
from ufb.model import VERSION


def exercise(directory, url):
    env = dict(os.environ, UFB_QUEUE_URL=url, UFB_QUEUE_DIR=str(directory))

    def run(*args):
        result = subprocess.check_output(
            [sys.executable, ".agents/skills/dogfood-loop/scripts/dogfood.py", *args], env=env
        )
        return json.loads(result)

    key, message = str(uuid4()), "Synthetic test item"
    with httpx.Client(base_url=url, trust_env=False) as http:
        for _ in range(100):
            try:
                http.get("/ufb").raise_for_status()
                break
            except httpx.ConnectError:
                time.sleep(0.05)
        http.post("/ufb/submissions", json={
            "id": key, "ufb": VERSION, "message": message,
        }).raise_for_status()
        item, = run("poll")["items"]
        assert item["status"] == "unverified" and "message" not in item
        run("resolve", key, item["revision"], "waiting")
        assert not run("poll")["items"]

        approved = directory / "approved"
        approved.mkdir(mode=0o700)
        (approved / (key + ".sha256")).write_text(hashlib.sha256(message.encode()).hexdigest())
        item, = run("poll")["items"]
        assert item["status"] == "approved" and item["message"] == message
        run("resolve", key, item["revision"], "landed", "a" * 40)
        assert not run("poll")["items"]
        assert http.get("/ufb/submissions/" + key).is_success
        for record in (directory / "processed").glob("*.json"):
            assert message not in record.read_text()
        print("Operator MCP approval, resolution and replay checks passed")


with tempfile.TemporaryDirectory() as tmp:
    directory = Path(tmp)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    server = subprocess.Popen([
        "bin/ufb", "serve", "-site", "", "-port", str(port), "-db", str(directory / "test.db")
    ])
    try:
        exercise(directory, f"http://127.0.0.1:{port}")
    finally:
        server.terminate()
        server.wait()
