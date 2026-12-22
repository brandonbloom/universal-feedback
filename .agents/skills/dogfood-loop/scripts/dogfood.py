"""Local operator MCP calls and deduplicated chat feedback logging."""

import argparse
import asyncio
import base64
from contextlib import asynccontextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import sys
import urllib.request
from uuid import UUID

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

SCHEMA = "https://brandonbloom.github.io/universal-feedback/spec/2026.12.20/manifest.schema.json"


@asynccontextmanager
async def connect(*, operator=True, confirmation=""):
    root = Path(__file__).resolve().parents[4]
    args = ["mcp", "-receiver", os.environ["UFB_QUEUE_URL"]]
    if operator:
        args.extend(["-queue", os.environ["UFB_QUEUE_DIR"]])
    env = {"UFB_CONFIRMED_REVISION": confirmation}
    if operator:
        helper = Path.home() / "Library/Application Support/UFB/Dogfood/scrub-image"
        env["UFB_EVIDENCE_HELPER"] = os.getenv("UFB_EVIDENCE_HELPER", str(helper))
    server = StdioServerParameters(
        env=env,
        command=str(root / "bin" / "ufb"),
        args=args,
    )
    async with stdio_client(server) as (rx, tx), ClientSession(rx, tx) as session:
        await session.initialize()
        yield session


async def invoke(session, tool, arguments):
    result = await session.call_tool(tool, arguments)
    if result.isError or result.structuredContent is None:
        raise RuntimeError(f"{tool} failed. Check the receiver and local state.")
    return result.structuredContent


async def call(tool, arguments):
    async with connect(confirmation=os.getenv("UFB_CONFIRMED_REVISION", "")) as session:
        return await invoke(session, tool, arguments)


def summary(raw):
    data = json.loads(raw)
    if not isinstance(data, dict) or set(data) != {"subject", "message"}:
        raise ValueError("Expected only subject and message")
    for field, limit in (("subject", 120), ("message", 16384)):
        value = data[field]
        if not isinstance(value, str) or not value.strip() or len(value) > limit:
            raise ValueError("Invalid summary")
        if any(not c.isprintable() and not (field == "message" and c == "\n") for c in value):
            raise ValueError("Invalid summary")
        data[field] = value.strip()
    return dict(data, subjectSource="generated", app="UFB chat")


async def send_log(data, origin, pending):
    # The local queue still takes the older format, so the producer only screens
    # the summary and picks its ID.
    async with connect(operator=False) as producer:
        draft = await invoke(producer, "draft_feedback", {
            k: data[k] for k in ("subject", "message", "app")
        })
    if draft["reviewFlags"] or draft["message"] != data["message"]:
        raise ValueError("Unsafe draft")
    key = str(UUID(draft["draft_id"]))
    # Reserve the ID before the first network write, even if the receipt gets lost.
    with pending.open("x") as record:
        record.write(key)
        record.flush()
        os.fsync(record.fileno())
    request = urllib.request.Request(
        origin.rstrip("/") + "/ufb/submissions",
        data=json.dumps(dict(data, id=key, artifacts=[], **{"$schema": SCHEMA})).encode(),
        headers={"Content-Type": "application/json"},
    )
    # The operator server has checked that this is a loopback origin.
    direct = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    with direct.open(request, timeout=30) as response:
        if json.load(response)["id"] != key:
            raise ValueError("Unexpected receipt")


async def log(data):
    # The operator checks the exact loopback origin and private directory
    # before any summary reaches the less restrictive producer.
    async with connect() as operator:
        await invoke(operator, "poll_feedback", {})
        origin = os.environ["UFB_QUEUE_URL"]
        directory = Path(os.environ["UFB_QUEUE_DIR"]) / "chat-log"
        directory.mkdir(mode=0o700, exist_ok=True)
        if directory.is_symlink() or directory.stat().st_mode & 0o077:
            raise PermissionError("Private chat log required")
        with (directory / ".lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            digest = hashlib.sha256(json.dumps([origin, data["message"]]).encode()).hexdigest()
            pending = directory / (digest + ".pending")
            done = directory / (digest + ".done")
            if done.exists():
                return {"id": str(UUID(done.read_text())), "status": "duplicate"}
            if not pending.exists():
                await send_log(data, origin, pending)
            key = str(UUID(pending.read_text()))
            page = await invoke(operator, "poll_feedback", {})
            item = next((row for row in page["items"] if row["id"] == key), None)
            if not item or item["status"] != "unverified" or item["attachments"] or item["unverifiedNotes"]:
                raise ValueError("Cannot safely resolve this revision")
            await invoke(operator, "resolve_feedback", {
                "id": key, "revision": item["revision"], "outcome": "skipped",
            })
            pending.rename(done)
            return {"id": key, "status": "logged"}


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="action", required=True)
    commands.add_parser("poll")
    commands.add_parser("log", help="Read a sanitized subject and message as JSON on stdin")
    evidence = commands.add_parser("evidence", help="Request a screened preview of a trusted revision")
    evidence.add_argument("id")
    evidence.add_argument("revision")
    evidence.add_argument("index", type=int, help="-1 types, 0 message, 1 and up attachments")
    evidence.add_argument("--image", type=Path, help="Create a private PNG outside the repository")
    resolve = commands.add_parser("resolve")
    resolve.add_argument("id")
    resolve.add_argument("revision")
    resolve.add_argument("outcome", choices=("landed", "skipped", "waiting"))
    resolve.add_argument("commit", nargs="?")
    options = vars(parser.parse_args())
    action = options.pop("action")
    if action == "log":
        try:
            print(json.dumps(asyncio.run(log(summary(sys.stdin.read())))))
        except Exception:
            sys.exit("Chat log incomplete. Check input, screening, queue and pending IDs. Retry only the same summary.")
        return
    if action == "evidence":
        destination = options.pop("image")
        preview = asyncio.run(call("read_evidence", options))
        encoded = preview.pop("pngBase64", None)
        if preview.get("kind") == "image":
            if destination is None:
                sys.exit("Choose --image with a new private PNG path.")
            target = destination.resolve()
            if target.is_relative_to(Path(__file__).resolve().parents[4]) or target.suffix != ".png":
                sys.exit("Choose a .png outside the checkout.")
            png = base64.b64decode(encoded, validate=True)
            if not png.startswith(b"\x89PNG\r\n\x1a\n"):
                sys.exit("Invalid preview.")
            with os.fdopen(os.open(target, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "wb") as f:
                f.write(png)
        print(json.dumps(preview, ensure_ascii=False))
        return
    args = {k: v for k, v in options.items() if v is not None}
    print(json.dumps(asyncio.run(call(action + "_feedback", args)), ensure_ascii=False))


if __name__ == "__main__":
    main()
