"""Wake a local Codex thread on Mac approval events. No report data in prompts."""

import argparse
import asyncio
from contextlib import closing
import fcntl
import os
from pathlib import Path
import select
import subprocess
import time
from uuid import UUID

from dogfood import call


PROMPT = (
    "UFB approval event. Run one $dogfood-loop pass on the configured local queue. "
    "Use the queue and receiver in the scheduled pass. Respect active work, check "
    "client parity, and land via scoped PRs. Do nothing if already handled."
)


def notify(page, sent, thread, run=subprocess.run):
    pending = {item["revision"] for item in page["items"] if item["status"] == "approved"}
    if pending - sent:
        result = run(["codex", "queue", "--thread", str(thread), "--message", PROMPT, "--resume"],
                     stdin=subprocess.DEVNULL, capture_output=True, timeout=20)
        if result.returncode:
            raise RuntimeError("Codex queue failed")
        status = "resume warning" if b"warning" in result.stderr.lower() else "accepted"
        print(f"Wake queued ({status})", flush=True)
    return pending


def watch(directory, check):
    # The composer renames a complete approval into place. Arm before the
    # initial scan so arrivals during MCP calls remain queued in the kernel.
    directory.mkdir(mode=0o700, exist_ok=True)
    fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        if os.fstat(fd).st_mode & 0o077:
            raise PermissionError("Approval directory must be private")
        with closing(select.kqueue()) as events:
            lost = select.KQ_NOTE_DELETE | select.KQ_NOTE_RENAME | select.KQ_NOTE_REVOKE
            event = select.kevent(fd, filter=select.KQ_FILTER_VNODE,
                                  flags=select.KQ_EV_ADD | select.KQ_EV_CLEAR,
                                  fflags=select.KQ_NOTE_WRITE | lost)
            events.control([event], 0)
            sent = set()
            while True:
                try:
                    sent = check(sent)
                except StopIteration:
                    raise
                except Exception as exc:
                    print(f"Wake failed ({type(exc).__name__}), retaining scheduled fallback", flush=True)
                if events.control([], 1)[0].fflags & lost:
                    raise RuntimeError("Approval directory changed, restart the watcher")
                time.sleep(0.1)  # Coalesce temporary file creation and rename.
    finally:
        os.close(fd)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--thread", type=UUID, required=True)
    options = parser.parse_args()
    os.environ.pop("UFB_CONFIRMED_REVISION", None)
    root = Path(os.environ["UFB_QUEUE_DIR"])
    if not root.is_absolute() or root.is_symlink() or root.stat().st_mode & 0o077:
        parser.error("Expected an absolute private queue directory")

    def check(sent):
        page = asyncio.run(asyncio.wait_for(call("poll_feedback", {}), 15))
        return notify(page, sent, options.thread)

    with (root / ".wake.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        print("Listening for approvals", flush=True)
        watch(root / "approved", check)


if __name__ == "__main__":
    main()
