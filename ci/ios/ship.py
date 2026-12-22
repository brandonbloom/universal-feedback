"""Upload iPhone builds of main to TestFlight. launchd runs a copy on the release Mac.

Only ships commits that the Mac updater's trust gate has already accepted.
"""

import argparse
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import time

REPO = "brandonbloom/universal-feedback"
STATE = Path.home() / "Library/Application Support/UFB/Dogfood"
SOURCE = STATE / "source"
RECORD = STATE / "testflight.json"
JOB = "com.fulbloom.ufb.testflight"
QUIET = 20 * 60  # Let a burst of merges finish.
GAP = 2 * 60 * 60  # Testers get a notification for every build.
MISSING = 10 * 60
ATTEMPTS = 3


def git(*args):
    return subprocess.check_output(["git", "-C", str(SOURCE), *args], text=True).strip()


def gh(*args):
    return subprocess.check_output(["gh", *args], text=True).strip()


def notify(message):
    script = "on run argv\ndisplay notification (item 1 of argv) with title \"UFB TestFlight\"\nend run"
    subprocess.run(["osascript", "-e", script, message], capture_output=True)


def save(record):
    fresh = RECORD.with_suffix(".new")
    fresh.write_text(json.dumps(record))
    fresh.replace(RECORD)


def changes_app(old, new):
    """Ask the CI planner, as of the new commit, whether the iPhone app changed."""
    planner = {"__name__": "projects"}
    exec(git("show", f"{new}:ci/projects.py"), planner)
    paths = git("diff", "--no-renames", "--name-only", "-z", old, new).split("\0")
    return any("ios" in planner["affected"](path) for path in paths if path and not path.startswith("ci/"))


def full_run(commit):
    """Return the newest full CI run on main for this commit: None, pending or its conclusion."""
    runs = json.loads(gh("run", "list", "--repo", REPO, "--workflow", "ci.yml", "--branch", "main", "--commit", commit,
                         "--event", "workflow_dispatch", "--limit", "1", "--json", "status,conclusion"))
    if not runs:
        return None
    return runs[0]["conclusion"] if runs[0]["status"] == "completed" else "pending"


def upload(commit):
    env = dict(os.environ, GIT_LFS_SKIP_SMUDGE="1")
    with tempfile.TemporaryDirectory(dir=STATE) as scratch:
        tree = Path(scratch) / "tree"
        subprocess.run(["git", "-C", str(SOURCE), "worktree", "add", "--quiet", "--detach", str(tree), commit],
                       env=env, check=True)
        try:
            return not subprocess.run(["caffeinate", "-i", "ci/ios/testflight", "upload"], cwd=tree, env=env).returncode
        finally:
            subprocess.run(["git", "-C", str(SOURCE), "worktree", "remove", "--force", str(tree)])


def choose(record, now):
    """Pick a settled, trusted commit that changes the app, and start its full CI run."""
    tip = (STATE / "verified-main").read_text().strip()
    if tip in (record["shipped"], record.get("failed")) or now < record.get("uploaded", 0) + GAP:
        return
    if now < int(git("show", "-s", "--format=%ct", tip)) + QUIET or not changes_app(record["shipped"], tip):
        return
    if gh("api", f"repos/{REPO}/commits/main", "--jq", ".sha") != tip:
        return  # The updater hasn't checked the newest merge yet.
    if full_run(tip) is None:
        gh("workflow", "run", "ci.yml", "--repo", REPO, "--ref", "main")
    print(time.strftime("%F %T"), "Testing", tip, flush=True)
    save(dict(record, candidate=tip, asked=now, attempts=0))


def tick(now):
    record = json.loads(RECORD.read_text())
    commit = record.get("candidate")
    if not commit:
        return choose(record, now)
    result = full_run(commit)
    rest = {key: value for key, value in record.items() if key not in ("candidate", "asked", "attempts")}
    if result is None:
        # Main moved just before the run started, so it tested a later commit.
        if now > record["asked"] + MISSING:
            save(rest)
    elif result == "pending":
        return
    elif result != "success":
        save(dict(rest, failed=commit))
        notify("The iPhone build wasn't uploaded because the full test run failed.")
    elif upload(commit):
        save(dict(rest, shipped=commit, uploaded=now))
        print(time.strftime("%F %T"), "Uploaded", commit, flush=True)
    elif record["attempts"] + 1 < ATTEMPTS:
        save(dict(record, attempts=record["attempts"] + 1))
    else:
        save(dict(rest, failed=commit))
        notify("The iPhone build couldn't be uploaded. See testflight.log in UFB/Dogfood.")


def install(shipped):
    if not (STATE / "verified-main").exists():
        sys.exit("Install the Mac updater first")
    shipped = git("rev-parse", shipped + "^{commit}")
    (STATE / "ship.py").write_bytes(Path(__file__).read_bytes())
    save({"shipped": shipped, "uploaded": time.time()})
    agent = Path.home() / "Library/LaunchAgents" / (JOB + ".plist")
    log = str(STATE / "testflight.log")
    env = {name: os.environ[name] for name in ("PATH", "XCODEGEN", "DEVELOPER_DIR") if name in os.environ}
    agent.write_bytes(plistlib.dumps(dict(
        Label=JOB, ProgramArguments=["/usr/bin/python3", "-I", str(STATE / "ship.py")], StartInterval=600,
        RunAtLoad=True, ProcessType="Background", LowPriorityIO=True, Nice=10, LimitLoadToSessionType="Aqua",
        EnvironmentVariables=env, StandardOutPath=log, StandardErrorPath=log)))
    domain = f"gui/{os.getuid()}"
    subprocess.run(["launchctl", "bootout", f"{domain}/{JOB}"], capture_output=True)
    subprocess.run(["launchctl", "bootstrap", domain, str(agent)], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--install", metavar="COMMIT", help="start the login job. COMMIT is already on TestFlight")
    args = parser.parse_args()
    if args.install:
        install(args.install)
    else:
        tick(time.time())
