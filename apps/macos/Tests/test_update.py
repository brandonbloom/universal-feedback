import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock

spec = importlib.util.spec_from_file_location("update", Path(__file__).parents[1] / "update.py")
update = importlib.util.module_from_spec(spec)
spec.loader.exec_module(update)


class UpdateTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.state = Path(folder.name).resolve()
        for name, value in {"STATE": self.state, "SOURCE": self.state / "source",
                            "APP": self.state / "Current.app", "RECEIVER": self.state / "Current.ufb"}.items():
            patch = mock.patch.object(update, name, value)
            patch.start()
            self.addCleanup(patch.stop)

    def test_receiver_waits_for_the_app(self):
        older, old, app, receiver = (self.state / (c * 64 + ext) for c, ext in (
            ("d", ".app"), ("a", "-app/Feedback.app"), ("b", "-app/Feedback.app"), ("c", ".ufb")))
        for path in (older, old, app):
            path.mkdir(parents=True)
        receiver.touch()
        update.APP.symlink_to(app)
        update.RECEIVER.symlink_to(receiver)
        live = set()
        with mock.patch.object(update, "running", lambda label, target: target in live), \
                mock.patch.object(update, "loaded", return_value=True), \
                mock.patch.object(update.subprocess, "run", wraps=subprocess.run) as run:
            self.assertFalse(update.settle())
            run.assert_not_called()
            live.add(app)
            run.side_effect = lambda *args, **kwargs: None
            self.assertFalse(update.settle())
            self.assertIn("SIGTERM", run.call_args.args[0])
            self.assertTrue(old.exists())
            live.add(receiver)
            run.side_effect = None
            self.assertTrue(update.settle())
        self.assertFalse(older.exists() or old.parent.exists())
        self.assertTrue(app.exists() and receiver.exists())

    def test_no_receiver_to_wait_for(self):
        app, receiver = self.state / ("a" * 64 + "-app/Feedback.app"), self.state / ("c" * 64 + ".ufb")
        app.mkdir(parents=True)
        receiver.touch()
        update.APP.symlink_to(app)
        update.RECEIVER.symlink_to(receiver)
        with mock.patch.object(update, "running", lambda label, target: target == app), \
                mock.patch.object(update, "loaded", return_value=False), \
                mock.patch.object(update.subprocess, "run") as run:
            self.assertTrue(update.settle())
            run.assert_not_called()

    def test_failed_commit_stops_retrying_until_main_moves(self):
        def fail(count, tip="one"):
            (self.state / "update-failure.json").write_text(json.dumps({"tip": tip, "count": count, "time": 1000}))

        self.assertEqual(update.attempts("one", 1000), 0)
        fail(1)
        self.assertIsNone(update.attempts("one", 1299))
        self.assertEqual(update.attempts("one", 1300), 1)
        fail(3)
        self.assertIsNone(update.attempts("one", 10**9))
        self.assertEqual(update.attempts("two", 1000), 0)


if __name__ == "__main__":
    unittest.main()
