"""Run from a reviewed copy outside the checkout, with the repo root as cwd."""

import json
from pathlib import Path
import subprocess
import sys
import tempfile

REPO = "brandonbloom/universal-feedback"
OWNER = "brandonbloom"
BASE = "c468535d3e128c03614a74fd6b2782ae5a495720"
STATE = Path.home() / "Library/Application Support/UFB/Dogfood"


def api(path):
    return json.loads(subprocess.check_output(["gh", "api", f"repos/{REPO}/{path}"]))


def verify_merge(sha, parent, fetch=api):
    commit = fetch("commits/" + sha)
    prs = fetch(f"commits/{sha}/pulls")
    if (not commit["commit"]["verification"]["verified"]
            or len(commit["parents"]) != 2 or commit["parents"][0]["sha"] != parent):
        raise ValueError("Expected a signed merge on the trusted first-parent chain")
    matches = [pr for pr in prs if pr["merge_commit_sha"] == sha]
    if len(matches) != 1:
        raise ValueError("Expected one merged pull request")
    pr = fetch(f"pulls/{matches[0]['number']}")
    if not (pr["merged"] and pr["merge_commit_sha"] == sha and
            pr["merged_by"]["login"] == pr["user"]["login"] == OWNER and
            pr["base"]["repo"]["full_name"] == pr["head"]["repo"]["full_name"] == REPO and
            pr["base"]["ref"] == "main" and pr["head"]["sha"] == commit["parents"][1]["sha"]):
        raise ValueError("Refusing an untrusted pull request")


def main():
    STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    marker = STATE / "verified-main"
    previous = marker.read_text().strip() if marker.exists() else BASE
    tip = subprocess.check_output(["git", "rev-parse", "origin/main"], text=True).strip()
    if tip == previous:
        return
    if api("git/ref/heads/main")["object"]["sha"] != tip:
        raise ValueError("Fetch the official main branch first")
    commits = subprocess.check_output(
        ["git", "rev-list", "--first-parent", "--reverse", f"{previous}..{tip}"], text=True)
    for sha in commits.splitlines():
        verify_merge(sha, previous)
        previous = sha
    if previous != tip:
        raise ValueError("Refusing a rollback")
    # Only execute the verified tree, never scripts from the active PR checkout.
    with tempfile.TemporaryDirectory(dir=STATE) as scratch:
        root = Path(scratch)
        builder = root / "dogfood.py"
        builder.write_bytes(subprocess.check_output(["git", "show", f"{tip}:apps/macos/dogfood.py"]))
        subprocess.run([sys.executable, "-I", str(builder), "--verified-tree", tip], check=True)
    temp = marker.with_suffix(".new")
    temp.write_text(tip)
    temp.replace(marker)


if __name__ == "__main__":
    main()
