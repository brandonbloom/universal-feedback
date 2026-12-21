import unittest

from ci.projects import affected


class Projects(unittest.TestCase):
    def test_scope(self):
        self.assertEqual(affected("docs/ios.md"), {"docs"})
        self.assertEqual(affected("build.py"), {"docs"})
        self.assertEqual(affected("extension/build.py"), {"extension"})
        self.assertEqual(affected("extension/popup.js"), {"extension", "ios", "macos"})
        self.assertEqual(affected("README.md"), set())
        self.assertEqual(affected("apps/ios/App/View.swift"), {"ios"})
        self.assertEqual(affected("apps/macos/project.yml"), {"macos"})
        self.assertEqual(affected("apps/safari/Info.plist"), {"ios", "macos"})
        self.assertEqual(affected("swift/Sources/UFB/Archive.swift"), {"swift", "ios", "macos"})
        self.assertEqual(affected("web/tests/review.test.js"), {"web"})
        self.assertEqual(affected("web/client.js"), {"web", "studio", "extension", "ios", "macos"})
        self.assertEqual(affected("android/build.gradle"), {"android"})
        self.assertEqual(affected("cmd/ufb/mcp.go"), {"cli"})
        self.assertEqual(affected("receiver/form.go"), {"receiver", "cli"})
        self.assertEqual(affected("archive.go"), {"go", "receiver", "cli"})
