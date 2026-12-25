"""Select independent checks from changed paths and direct consumers."""

import json
import os
import subprocess
from pathlib import Path

APPLE = {"ios", "macos"}
GO = {"go", "receiver", "cli", "sink"}
WEB = {"docs", "web", "studio", "extension", "storybook", *APPLE}
# Light pull request checks that share one job, because GitHub bills whole minutes per job.
QUICK = {"extension", "live", "planner", "python", "relay", "storybook", "studio", "web"}
ALL = GO | WEB | {"relay", "android", "docs", "dogfood", "live", "planner", "python", "sink", "swift"}


def affected(path):
    p = Path(path)
    if path.startswith(("apps/ios/Snapshots/", "apps/macos/Snapshots/", "storybook/Snapshots/")):
        return {"docs"}
    if path in {"go.mod", "go.sum"}:
        return GO
    if path.startswith("sink/"):
        return {"sink"} if path.endswith("_test.go") else {"sink", "cli"}
    if path == "ci/sink.sh":
        return {"sink"}
    if path == "spec/examples/destinations.json":
        return {"docs", "swift", "web"}
    if path.startswith("spec/"):
        return {"docs", "sink"}
    if path == "cmd/ufb/sink.go":
        return {"sink", "cli"}
    if len(p.parts) == 1 and p.suffix == ".go":
        return {"go"} if path.endswith("_test.go") else {"go", "sink", "cli"}
    if path.startswith("relay/"):
        return {"relay"}
    if path.startswith("receiver/"):
        return {"receiver"} if path.endswith("_test.go") else {"receiver", "cli"}
    if path.startswith(".agents/skills/dogfood-loop/") or path in {
        "cmd/ufb/queue.go", "cmd/ufb/evidence.go", "cmd/ufb/mcp.go", "tests/dogfood.py"
    }:
        return {"cli", "dogfood"} if path.startswith("cmd/") else {"dogfood"}
    if path.startswith("ci/evidence/"):
        return {"macos"}
    if path.startswith("cmd/ufb/"):
        return {"cli"}
    if path.startswith("web/examples/little-list/"):
        return {"docs", "live"}
    if path.startswith("examples/go/"):
        return {"go"}
    if path.startswith("examples/python/"):
        return {"python"}
    if path.startswith("swift/Examples/"):
        return {"swift"}
    if path.startswith("swift/"):
        return {"swift"} if path.startswith("swift/Tests/") else {"swift", *APPLE}
    if path.startswith("android/"):
        return {"android"}
    if path.startswith("ci/ios/"):
        return {"ios"}
    if path.startswith("apps/safari/"):
        return APPLE
    if path in {
        "apps/macos/Sources/Feedback/Choices.swift",
        "apps/macos/Sources/Feedback/ComposeFeedbackIntent.swift",
        "apps/macos/Sources/Feedback/DestinationSuggestions.swift",
        "apps/macos/Sources/Feedback/DraftFile.swift",
        "apps/macos/Sources/Feedback/EmailMessage.swift",
        "apps/macos/Sources/Feedback/FeedbackBrand.swift",
        "apps/macos/Sources/Feedback/FeedbackTitle.swift",
        "apps/macos/Sources/Feedback/FromLine.swift",
        "apps/macos/Sources/Feedback/MediaCommentEditor.swift",
        "apps/macos/Sources/Feedback/MessageDocument.swift",
        "apps/macos/Sources/Feedback/MessageViews.swift",
        "apps/macos/Sources/Feedback/MissingAttachment.swift",
        "apps/macos/Sources/Feedback/PhotoLocation.swift",
        "apps/macos/Sources/Feedback/ReportReference.swift",
        "apps/macos/Sources/Feedback/RuleSettings.swift",
        "apps/macos/Sources/Feedback/Secrets.swift",
        "apps/macos/Sources/Feedback/SecurityRoute.swift",
        "apps/macos/Sources/Feedback/SendQuestionRow.swift",
    }:
        return APPLE
    if path.startswith(("apps/ios/", "apps/macos/")):
        return {p.parts[1]}
    if path.startswith("storybook/"):
        return {"storybook"}
    if path.startswith("apps/web/"):
        return {"studio", "storybook"} if p.suffix in {".html", ".css", ".js"} else {"studio"}
    if path == "extension/build.py":
        return {"extension"}
    if path.startswith("extension/"):
        return {"extension", "storybook", *APPLE}
    if path.startswith("web/vendor/"):
        return {"docs", "web", "studio", "storybook", "relay"}
    if path.startswith("web/"):
        if path in {"web/message.js", "web/report.js"}:
            return {*WEB, "relay"}
        if p.name in {"annotations.js", "draft.js", "mail.js", "sink.js"}:
            return WEB
        if path == "web/selection.js":
            return {"docs", "web", "extension", "storybook", *APPLE}
        if path in {"web/extension.js", "web/package.json"}:
            return {"web", "extension", "storybook", *APPLE}
        if p.name in {
            "choices.js", "composer.js", "destination.js", "destination-details.js", "draft-fields.js", "draft-media.js", "drafts.js",
            "form.js", "from.js", "icons.js", "id.js",
            "location.js", "mask-editor.js", "media-editor.js", "message-editor.js", "message-marks.js", "privacy.js", "secrets.js",
            "security.js", "send-check.js", "settings.js", "signature.js", "suggestions.js",
        }:
            return WEB
        if p.name == "collect.js":
            return {"docs", "web", "studio", "storybook"}
        if p.parent == Path("web") and p.suffix == ".js":
            return {"docs", "web", "storybook"}
        return {"web"}
    if path == "tests/extension.py":
        return {"extension"}
    if path == "tests/live.py":
        return {"live"}
    if path.startswith("ufb/"):
        return {"python", "docs"} if p.name == "__init__.py" else {"python"}
    if path == "tests/test_python_report.py":
        return {"python"}
    if path.startswith(("docs/", "site/", "examples/")) or path in {
        "site_sections.py", "handbook.py", "references.py",
        "registry.json", "tests/test_contract.py", "LICENSE",
    }:
        return {"docs"}
    if path == "build.py":
        return {"docs"}
    if path.startswith("requirements"):
        return {"docs", "python", "studio", "web", "extension", "dogfood", "live", "storybook"}
    if path.startswith(("ci/", ".github/workflows/")) or path == "Makefile":
        return {"planner"}
    return set()


def git(*args):
    return subprocess.check_output(["git", *args]).decode().strip()


def changes():
    event = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    pr = event["pull_request"]
    head = pr["head"]["sha"]
    base = git("merge-base", pr["base"]["sha"], head)
    return git("diff", "--no-renames", "--name-only", "-z", base, head).split("\0")


def runner(job):
    if job in APPLE:
        # GitHub's standard runners are free in public repositories. Never use a self-hosted one here.
        # Accurate text recognition, which the masking test needs, fails on the hosted macOS 27.0.1 image.
        return "macos-latest" if job == "macos" else "xcode-27"
    if job == "quick":
        return "ubuntu-slim"
    # Hurl's Linux build needs libxml2.so.2, which Ubuntu 26.04 dropped.
    return "ubuntu-24.04" if job == "sink" else "ubuntu-latest"


def plan(event, paths=()):
    if event == "pull_request":
        projects = set().union(*(affected(path) for path in paths if path))
        jobs = {name: {name} for name in projects - QUICK - APPLE}
        jobs |= {"quick": projects & QUICK, "apple": projects & APPLE}
        suite = "basic"
    elif event in {"schedule", "workflow_dispatch"}:
        jobs = {name: {name} for name in ALL}
        suite = "full"
    else:
        raise ValueError(f"Unexpected CI event {event}")
    return [
        {"job": job, "projects": sorted(jobs[job]), "suite": suite, "runner": runner(job)}
        for job in sorted(jobs) if jobs[job]
    ]


if __name__ == "__main__":
    event = os.environ["GITHUB_EVENT_NAME"]
    rows = plan(event, changes() if event == "pull_request" else ())
    print("matrix=" + json.dumps({"include": rows}))
    print("active=" + str(bool(rows)).lower())
