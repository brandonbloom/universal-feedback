import importlib.util
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock

HERE = Path(__file__).parent
spec = importlib.util.spec_from_file_location("ship", HERE / "ship.py")
ship = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ship)
NOW = 10**10


class ShipTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        state = Path(folder.name)
        self.state, self.source = state, state / "source"
        self.source.mkdir()
        self.runs, self.started, self.uploaded, self.works = {}, [], [], True
        for name, value in {"STATE": state, "SOURCE": self.source, "RECORD": state / "testflight.json",
                            "gh": self.gh, "upload": self.upload, "notify": mock.Mock()}.items():
            patch = mock.patch.object(ship, name, value)
            patch.start()
            self.addCleanup(patch.stop)
        self.git("init", "-q", "-b", "main")
        self.first = self.commit("ci/projects.py", (HERE.parent / "projects.py").read_text())
        ship.save({"shipped": self.first})

    def git(self, *args):
        date = "2026-01-01T00:00:00Z"
        env = dict(os.environ, GIT_AUTHOR_DATE=date, GIT_COMMITTER_DATE=date)
        return subprocess.check_output(["git", "-C", str(self.source), "-c", "user.name=t", "-c", "user.email=t@example.com",
                                        "-c", "commit.gpgsign=false", *args], env=env, text=True).strip()

    def commit(self, path, text):
        file = self.source / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
        self.git("add", ".")
        self.git("commit", "-qm", path)
        self.main = self.git("rev-parse", "HEAD")
        (self.state / "verified-main").write_text(self.main)
        return self.main

    def gh(self, *args):
        if args[0] == "api":
            return self.main
        if args[1] == "list":
            run = self.runs.get(args[args.index("--commit") + 1])
            return json.dumps([run] if run else [])
        self.started.append(self.main)
        return ""

    def upload(self, commit):
        self.uploaded.append(commit)
        return self.works

    def finish(self, commit, conclusion):
        self.runs[commit] = {"status": "completed", "conclusion": conclusion}

    def record(self):
        return json.loads(ship.RECORD.read_text())

    def test_ships_an_app_change_once_after_full_ci(self):
        tip = self.commit("apps/ios/App/View.swift", "one")
        ship.tick(NOW)
        self.assertEqual(self.started, [tip])
        self.runs[tip] = {"status": "in_progress", "conclusion": ""}
        ship.tick(NOW + 60)
        self.assertEqual(self.uploaded, [])
        later = self.commit("apps/ios/App/View.swift", "two")  # Main may move while CI runs.
        self.finish(tip, "success")
        ship.tick(NOW + 120)
        self.assertEqual(self.uploaded, [tip])
        ship.tick(NOW + 180)
        self.assertEqual(self.started, [tip])
        ship.tick(NOW + 120 + ship.GAP)
        self.assertEqual(self.started, [tip, later])

    def test_ignores_other_changes(self):
        self.commit("relay/worker.mjs", "x")
        self.commit("ci/ios/ship.py", "x")
        ship.tick(NOW)
        self.assertEqual(self.started, [])

    def test_waits_for_quiet_and_for_the_trust_gate(self):
        tip = self.commit("swift/Sources/A.swift", "x")
        ship.tick(int(self.git("show", "-s", "--format=%ct", tip)) + 60)
        self.main = "newer"
        ship.tick(NOW)
        self.assertEqual(self.started, [])

    def test_failed_ci_never_uploads(self):
        tip = self.commit("apps/ios/App/View.swift", "x")
        ship.tick(NOW)
        self.finish(tip, "failure")
        ship.tick(NOW + 60)
        ship.tick(NOW + 120)
        self.assertEqual((self.uploaded, self.started), ([], [tip]))
        ship.notify.assert_called_once()

    def test_upload_gives_up_after_three_tries(self):
        tip, self.works = self.commit("apps/ios/App/View.swift", "x"), False
        ship.tick(NOW)
        self.finish(tip, "success")
        for minute in range(6):
            ship.tick(NOW + minute * 60)
        self.assertEqual(self.uploaded, [tip] * 3)
        self.assertEqual(self.record()["shipped"], self.first)

    def test_starts_over_when_ci_tested_another_commit(self):
        self.commit("apps/ios/App/View.swift", "x")
        ship.tick(NOW)
        ship.tick(NOW + ship.MISSING + 1)
        self.assertNotIn("candidate", self.record())


if __name__ == "__main__":
    unittest.main()
