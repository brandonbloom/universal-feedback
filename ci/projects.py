"""Select independent checks from changed paths and direct consumers."""

import json
import os
import subprocess
from pathlib import Path

APPLE = {"ios", "macos"}
GO = {"go", "receiver", "cli"}
WEB = {"web", "studio", "extension", *APPLE}
ALL = {*GO, *WEB, "docs", "python", "android", "swift", "live"}


def affected(path):
    p = Path(path)
    if path in {"go.mod", "go.sum"} or len(p.parts) == 1 and p.suffix == ".go":
        return {"go"} if path.endswith("_test.go") else GO
    if path.startswith("receiver/"):
        return {"receiver"} if path.endswith("_test.go") else {"receiver", "cli"}
    if path.startswith("cmd/ufb/"):
        return {"cli"}
    if path.startswith("swift/"):
        return {"swift"} if path.startswith("swift/Tests/") else {"swift", *APPLE}
    if path.startswith("android/"):
        return {"android"}
    if path.startswith("apps/safari/"):
        return APPLE
    if path.startswith(("apps/ios/", "apps/macos/")):
        return {p.parts[1]}
    if path.startswith("apps/web/"):
        return {"studio"}
    if path.startswith("extension/"):
        return {"extension", *APPLE}
    if path.startswith("web/"):
        if p.name in {"annotations.js", "client.js", "archive.js", "discovery.js", "routes.js"}:
            return WEB
        if p.name == "collect.js":
            return {"web", "studio"}
        return {"web"}
    if path == "tests/extension.py":
        return {"extension"}
    if path == "tests/live.py":
        return {"live"}
    if path.startswith("ufb/"):
        return {"python", "docs"} if p.name in {"model.py", "server.py", "routes.py"} else {"python"}
    if path in {"tests/test_python_sdk.py", "tests/test_protocol.py"}:
        return {"python"}
    if path.startswith(("docs/", "site/", "examples/", "spec/")) or path in {
        "site_sections.py", "handbook.py", "api_reference.py", "references.py",
        "registry.json", "tests/test_contract.py", "ADOPTION.md", "HANDOFF.md",
    }:
        return {"docs"}
    if path in {"build.py", "contract.py"}:
        return {"docs", "extension"} if path == "build.py" else {"docs"}
    if path.startswith("requirements"):
        return {"docs", "python", "studio", "web", "extension"}
    if path.startswith(("ci/", ".github/workflows/")) or path == "Makefile":
        return {"planner"}
    return set()


def git(*args):
    return subprocess.check_output(["git", *args]).decode().strip()


def changes():
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    if "pull_request" in event:
        base = event["pull_request"]["base"]["sha"]
        head = event["pull_request"]["head"]["sha"]
        base = git("merge-base", base, head)
    else:
        base, head = event["before"], event["after"]
        if base == "0" * 40:
            base = git("merge-base", "origin/main", head)
    return git("diff", "--no-renames", "--name-only", "-z", base, head).split("\0")


if __name__ == "__main__":
    projects = set().union(*(affected(path) for path in changes() if path))
    rows = [{"project": name, "runner": "macos-latest" if name in APPLE | {"swift", "live"}
             else "ubuntu-latest"} for name in sorted(projects)]
    print("matrix=" + json.dumps({"include": rows}))
    print("active=" + str(bool(rows)).lower())
