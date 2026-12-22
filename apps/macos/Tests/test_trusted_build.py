import copy
import importlib.util
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("trusted_build", Path(__file__).parents[1] / "trusted_build.py")
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)


class GateTest(unittest.TestCase):
    def setUp(self):
        repo = {"repo": {"full_name": gate.REPO}}
        self.commit = {"commit": {"verification": {"verified": True}}, "committer": {"login": "web-flow"},
                       "parents": [{"sha": "base"}, {"sha": "head"}]}
        self.pr = {"number": 7, "merged": True, "merge_commit_sha": "tip", "merged_by": {"login": gate.OWNER},
                   "user": {"login": gate.OWNER}, "base": {**repo, "ref": "main"}, "head": {**repo, "sha": "head"}}

    def check(self, commit=None, pr=None, listed=True):
        commit = {**copy.deepcopy(self.commit), **(commit or {})}
        pr = {**copy.deepcopy(self.pr), **(pr or {})}
        gate.verify_merge("tip", "base", {"commits/tip": commit, "commits/tip/pulls": [pr] if listed else [],
                                          "pulls/7": pr}.__getitem__)

    def test_accepts_merge_and_squash(self):
        self.check()
        self.check({"parents": [{"sha": "base"}]})

    def test_refuses_everything_else(self):
        squash = {"parents": [{"sha": "base"}]}
        unsigned = {"commit": {"verification": {"verified": False}}}
        for commit, pr, listed in [
            (unsigned, {}, True), ({**squash, **unsigned}, {}, True),
            ({**squash, "committer": {"login": gate.OWNER}}, {}, True), ({**squash, "committer": None}, {}, True),
            (squash, {}, False), ({"parents": [{"sha": "other"}]}, {}, True), ({"parents": []}, {}, True),
            (squash, {"user": {"login": "someone"}}, True), (squash, {"merged_by": {"login": "someone"}}, True),
            (squash, {"head": {"repo": {"full_name": "someone/fork"}, "sha": "head"}}, True),
            ({}, {"head": {"repo": {"full_name": gate.REPO}, "sha": "other"}}, True),
        ]:
            with self.subTest(commit=commit, pr=pr, listed=listed), self.assertRaises(ValueError):
                self.check(commit, pr, listed)


if __name__ == "__main__":
    unittest.main()
