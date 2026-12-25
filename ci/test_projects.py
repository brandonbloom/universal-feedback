import re
import unittest
from pathlib import Path

from ci.projects import affected, plan


class Projects(unittest.TestCase):
    def test_scope(self):
        self.assertEqual(affected("ci/evidence/scrub.swift"), {"macos"})
        self.assertEqual(affected("cmd/ufb/evidence.go"), {"cli", "dogfood"})
        self.assertEqual(affected("relay/worker.mjs"), {"relay"})
        self.assertEqual(affected("ci/ios/testflight"), {"ios"})
        self.assertEqual(affected("apps/ios/Snapshots/Proof/phone.dark.png"), {"docs"})
        self.assertEqual(affected("apps/macos/Snapshots/Proof/mac.light.png"), {"docs"})
        self.assertEqual(affected("storybook/Snapshots/popup.png"), {"docs"})
        self.assertEqual(affected("spec/examples/destinations.json"), {"docs", "swift", "web"})
        self.assertEqual(affected("docs/ios.md"), {"docs"})
        self.assertEqual(affected("build.py"), {"docs"})
        self.assertEqual(affected("extension/build.py"), {"extension"})
        self.assertEqual(affected("extension/popup.js"), {"extension", "ios", "macos", "storybook"})
        self.assertEqual(affected("README.md"), set())
        for name in ("Choices", "DraftFile", "EmailMessage", "FeedbackBrand", "PhotoLocation", "RuleSettings", "Secrets", "SendQuestionRow"):
            self.assertEqual(affected(f"apps/macos/Sources/Feedback/{name}.swift"), {"ios", "macos"})
        self.assertEqual(affected("apps/macos/Sources/Feedback/FeedbackTitle.swift"), {"ios", "macos"})
        self.assertEqual(affected("apps/macos/Sources/Feedback/MediaCommentEditor.swift"), {"ios", "macos"})
        self.assertEqual(affected("apps/macos/Sources/Feedback/MessageViews.swift"), {"ios", "macos"})
        self.assertEqual(affected("apps/macos/Sources/Feedback/MissingAttachment.swift"), {"ios", "macos"})
        self.assertEqual(affected("apps/macos/Sources/Feedback/ComposeFeedbackIntent.swift"), {"ios", "macos"})
        self.assertEqual(affected("apps/macos/Sources/Feedback/ReportReference.swift"), {"ios", "macos"})
        self.assertEqual(affected("apps/ios/App/View.swift"), {"ios"})
        self.assertEqual(affected("apps/macos/project.yml"), {"macos"})
        self.assertEqual(affected("apps/safari/Info.plist"), {"ios", "macos"})
        self.assertEqual(affected("swift/Sources/UFB/Report.swift"), {"swift", "ios", "macos"})
        self.assertEqual(affected("web/tests/review.test.js"), {"web"})
        self.assertEqual(affected("web/vendor/js-yaml.js"), {"docs", "web", "studio", "storybook", "relay"})
        for name in ("annotations", "mail", "sink"):
            self.assertEqual(affected(f"web/{name}.js"), affected("web/draft.js"))
        for name in ("message", "report"):
            self.assertEqual(affected(f"web/{name}.js"), affected("web/draft.js") | {"relay"})
        self.assertEqual(affected("web/draft.js"), {"docs", "web", "studio", "extension", "ios", "macos", "storybook"})
        self.assertEqual(affected("android/build.gradle"), {"android"})
        self.assertEqual(affected("cmd/ufb/mcp.go"), {"cli", "dogfood"})
        self.assertEqual(affected(".agents/skills/dogfood-loop/SKILL.md"), {"dogfood"})
        self.assertEqual(affected("receiver/receiver.go"), {"receiver", "cli"})
        self.assertEqual(affected("draft.go"), {"go", "sink", "cli"})

    def test_sink(self):
        self.assertEqual(affected("sink/store.go"), {"sink", "cli"})
        self.assertEqual(affected("sink/sink_test.go"), {"sink"})
        self.assertEqual(affected("cmd/ufb/sink.go"), {"sink", "cli"})
        self.assertEqual(affected("spec/hurl/sending.hurl"), {"docs", "sink"})
        self.assertEqual(affected("ci/sink.sh"), {"sink"})
        self.assertEqual(affected("go.mod"), {"go", "receiver", "cli", "sink"})

    def test_sdk_examples(self):
        self.assertEqual(affected("web/examples/little-list/demo.js"), {"docs", "live"})
        self.assertEqual(affected("examples/go/main.go"), {"go"})
        self.assertEqual(affected("examples/python/__main__.py"), {"python"})
        self.assertEqual(affected("swift/Examples/LittleList/Package.swift"), {"swift"})
        self.assertEqual(affected("android/examples/little-list/build.gradle"), {"android"})

    def test_storybook_dependencies(self):
        self.assertEqual(affected("storybook/package-lock.json"), {"storybook"})
        self.assertEqual(affected("apps/web/index.html"), {"studio", "storybook"})
        self.assertEqual(affected("web/draft-fields.js"), affected("web/draft.js"))
        for name in ("choices", "composer", "destination", "destination-details", "draft-media", "form", "icons", "location", "mask-editor", "media-editor", "message-marks", "secrets", "send-check", "settings", "signature", "suggestions"):
            self.assertEqual(affected(f"web/{name}.js"), affected("web/draft.js"))
        self.assertEqual(affected("web/collect.js"), {"docs", "web", "studio", "storybook"})
        self.assertEqual(affected("web/selection.js"), {"docs", "web", "extension", "storybook", "ios", "macos"})
        for path in ("web/extension.js", "web/package.json"):
            self.assertEqual(affected(path), {"web", "extension", "storybook", "ios", "macos"})

    def test_pr_checks_are_scoped_and_deduplicated(self):
        rows = plan("pull_request", ["docs/mcp.md", "cmd/ufb/mcp.go", "cmd/ufb/queue.go"])
        self.assertEqual([row["job"] for row in rows], ["cli", "docs", "dogfood"])
        self.assertEqual({row["suite"] for row in rows}, {"basic"})
        self.assertEqual(plan("pull_request", ["README.md"]), [])

    def test_light_pr_checks_share_a_job(self):
        rows = {row["job"]: row for row in plan("pull_request", ["extension/popup.js"])}
        self.assertEqual({job: row["projects"] for job, row in rows.items()},
                         {"apple": ["ios", "macos"], "quick": ["extension", "storybook"]})
        self.assertEqual(rows["quick"]["runner"], "ubuntu-slim")

    def test_full_runs_are_independent_of_changes(self):
        for event in ("schedule", "workflow_dispatch"):
            rows = plan(event)
            self.assertEqual({row["suite"] for row in rows}, {"full"})
            self.assertEqual([row["projects"] for row in rows], [[row["job"]] for row in rows])
            self.assertEqual({row["job"] for row in rows}, {
                "android", "cli", "docs", "dogfood", "extension", "go", "ios", "live", "macos",
                "planner", "python", "receiver", "relay", "sink", "storybook", "studio", "swift", "web",
            })

    def test_only_full_runs_use_a_mac(self):
        rows = plan("pull_request", ["swift/Sources/UFB/Report.swift", "tests/live.py"])
        self.assertTrue(all(row["runner"].startswith("ubuntu") for row in rows))
        self.assertEqual({row["job"]: row["runner"] for row in plan("schedule") if not row["runner"].startswith("ubuntu")},
                         {"ios": "xcode-27", "macos": "macos-latest"})

    def test_workflows_only_use_free_hosted_runners(self):
        # Larger runners cost money even in a public repository, and a fork could take over our own Mac.
        for path in Path(".github/workflows").glob("*.y*ml"):
            text = path.read_text()
            self.assertEqual(re.findall(r"mac-vm|self-hosted|[\w.-]+-x?large", text), [], path)
            for label in re.findall(r"runs-on: +(.+)", text):
                self.assertIn(label, {"ubuntu-latest", "ubuntu-slim", "xcode-27", "macos-latest", "${{ matrix.runner }}"}, path)

    def test_workflow_actions_are_pinned(self):
        for path in Path(".github/workflows").glob("*.y*ml"):
            for action in re.findall(r"uses: +(\S+)", path.read_text()):
                self.assertRegex(action, r"@[0-9a-f]{40}$", f"{path} should pin {action} to a commit")

    def test_push_does_not_schedule_ci(self):
        with self.assertRaises(ValueError):
            plan("push")
