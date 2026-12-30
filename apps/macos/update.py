"""Keep the installed Mac app and local receiver current. launchd runs a copy every minute."""

import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time

STATE = Path.home() / "Library/Application Support/UFB/Dogfood"
SOURCE = STATE / "source"
APP = STATE / "Current.app"
RECEIVER = STATE / "Current.ufb"
COMPOSER_JOB = "com.fulbloom.ufb.composer"
RECEIVER_JOB = "com.fulbloom.ufb.receiver"
RETRY_SECONDS = (0, 300, 1800)


def job(label):
    return f"gui/{os.getuid()}/{label}"


def loaded(label):
    return not subprocess.run(["launchctl", "print", job(label)], capture_output=True).returncode


def running(label, target):
    """Check whether a job's process came from this build. Links hide the difference."""
    status = subprocess.run(["launchctl", "print", job(label)], capture_output=True, text=True).stdout
    pid = re.search(r"^\s*pid = (\d+)$", status, re.M)
    if not pid:
        return False
    files = subprocess.run(["/usr/sbin/lsof", "-a", "-p", pid[1], "-d", "txt", "-Fn"],
                           capture_output=True, text=True).stdout.splitlines()
    return any(name == f"n{target}" or name.startswith(f"n{target}/") for name in files)


def settle():
    """Restart the receiver only after the app has moved, so both speak the same format."""
    app, receiver = APP.resolve(), RECEIVER.resolve()
    if not running(COMPOSER_JOB, app):
        return False
    # An app that sends to a tracker needs no receiver here.
    if loaded(RECEIVER_JOB) and not running(RECEIVER_JOB, receiver):
        # The receiver finishes open requests, exits, and launchd starts the new build.
        subprocess.run(["launchctl", "kill", "SIGTERM", job(RECEIVER_JOB)], capture_output=True)
        return False
    prune({app, receiver})
    return True


def prune(keep):
    with (STATE / "stage.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        for path in STATE.iterdir():
            current = any(path == item or path in item.parents for item in keep)
            if re.fullmatch(r"[0-9a-f]{64}(\.app|\.ufb|-app)", path.name) and not current:
                subprocess.run(["rm", "-rf", str(path)], check=True)


def attempts(tip, now):
    """Return earlier failures for this commit, or None while waiting to retry."""
    try:
        failure = json.loads((STATE / "update-failure.json").read_text())
    except (FileNotFoundError, ValueError):
        return 0
    if failure["tip"] != tip:
        return 0
    count = failure["count"]
    if count >= len(RETRY_SECONDS) or now < failure["time"] + RETRY_SECONDS[count]:
        return None
    return count


def notify(message):
    script = "on run argv\ndisplay notification (item 1 of argv) with title \"Universal Feedback\"\nend run"
    subprocess.run(["osascript", "-e", script, message], capture_output=True)


def update(git=("git", "-C", str(SOURCE))):
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0", GIT_LFS_SKIP_SMUDGE="1", UFB_SKIP_SNAPSHOTS="1")
    remote = subprocess.run([*git, "ls-remote", "origin", "refs/heads/main"], env=env, capture_output=True, text=True)
    if remote.returncode or not remote.stdout:
        return False  # Offline or asleep. Try again next minute.
    tip = remote.stdout.split()[0]
    if tip == (STATE / "verified-main").read_text().strip():
        return False
    count = attempts(tip, time.time())
    if count is None:
        return False
    print(time.strftime("%F %T"), "Updating to", tip, flush=True)
    try:
        subprocess.run([*git, "fetch", "--quiet", "origin", "main"], env=env, check=True)
        subprocess.run([sys.executable, "-I", str(STATE / "trusted_build.py")], cwd=SOURCE, env=env, check=True)
    except subprocess.CalledProcessError as error:
        print(error, flush=True)
        count += 1
        (STATE / "update-failure.json").write_text(json.dumps({"tip": tip, "count": count, "time": time.time()}))
        if count == len(RETRY_SECONDS):
            notify("An update failed. You still have the previous version. See update.log in UFB/Dogfood.")
        return False
    return True


def main():
    settle()
    if update():
        # An idle app moves within seconds. Otherwise a later run finishes the job.
        for _ in range(30):
            if settle():
                print("Update running", flush=True)
                break
            time.sleep(2)


if __name__ == "__main__":
    main()
