"""Guard the published boundary and examples from accidental drift."""

import gzip
import json
from html.parser import HTMLParser
from pathlib import Path
from unittest import TestCase

from ufb import __version__


class Links(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links = []

    def handle_starttag(self, tag, attrs):
        for name, value in attrs:
            if (
                name in ("src", "srcset", "href")
                and "://" not in value
                and not value.startswith(("data:", "#"))
            ):
                self.links.append(value.split("#")[0])


class Contract(TestCase):
    def test_embed_sizes(self):
        page = Path("dist/web.html").read_text()
        self.assertNotIn("<!-- embed-sizes -->", page)
        for label, names in (
            ("Page load", ["embed", "selection"]),
            ("First open", ["composer", "draft", "draft-fields", "draft-media", "drafts", "suggestions", "report", "message",
                            "message-editor", "message-marks", "secrets", "send-check", "from", "destination-details", "signature", "icons", "id", "plugins"]),
            ("Screenshot or recording", ["collect"]),
            ("Preview scrub", ["privacy"]),
            ("Annotate page", ["visual-feedback"]),
            ("Annotate media", ["media-editor"]),
            ("Cover details", ["mask-editor", "extension"]),
            ("Ask for details", ["form"]),
            ("Design suggestions", ["design-feedback"]),
            ("Prepare annotations", ["annotations"]),
            ("Extension check", ["bridge"]),
            ("Send", ["sink"]),
            ("Send by email", ["mail"]),
            ("Open a GitHub issue", ["issue", "mail"]),
        ):
            with self.subTest(label=label):
                modules = [Path(f"dist/web/{name}.js").read_bytes() for name in names]
                raw = sum(map(len, modules))
                zipped = sum(len(gzip.compress(m, compresslevel=9, mtime=0)) for m in modules)
                if label == "Page load":
                    self.assertLessEqual(zipped, 3 * 1024)
                row = page.split(f"<td>{label}</td>", 1)[-1].split("</tr>", 1)[0]
                self.assertIn(f">{len(names)}</td>", row)
                self.assertIn(f">{raw:,} B</td>", row)
                self.assertIn(f">{zipped:,} B</td>", row)

    def test_versions(self):
        web = json.loads(Path("web/package.json").read_text())["version"]
        lock = json.loads(Path("web/package-lock.json").read_text())
        self.assertEqual((lock["version"], lock["packages"][""]["version"]), (web, web))
        self.assertIn(f"/web-v{web}/fulbloom-ufb-{web}.tgz", Path("docs/web.md").read_text())
        for entry in json.loads(Path("dist/registry.json").read_text()):
            expected = web if entry["entry"].startswith("web/") else __version__
            self.assertEqual(entry["version"], expected, entry["name"])
        self.assertEqual(
            json.loads(Path("extension/manifest.json").read_text())["version"], __version__
        )

    def test_docs_destination(self):
        # The docs take feedback as GitHub issues, which a site description can't say.
        self.assertFalse(Path("dist/.well-known/ufb.json").exists())

    def test_review_images(self):
        handbook = Path("dist/handbook.html").read_text()
        self.assertNotIn('src="screens/', handbook)
        self.assertNotIn('srcset="screens/', handbook)
        count = handbook.count('<img class="screen"')
        self.assertGreaterEqual(count, 8)
        self.assertEqual(handbook.count('<source media="(prefers-color-scheme: dark)"'), count)
        self.assertEqual(handbook.count("data:image/png;base64,"), count * 2)
        for image in Path("dist/screens").glob("*.png"):
            self.assertTrue(image.read_bytes().startswith(b"\x89PNG\r\n\x1a\n"), image)

    def test_site(self):
        self.assertTrue(Path("dist/index.html").exists(), "Run python build.py first")
        for page in Path("dist").glob("*.html"):
            parser = Links()
            parser.feed(page.read_text())
            for url in parser.links:
                target = page.parent / url
                if url.endswith("/"):
                    target /= "index.html"
                self.assertTrue(target.is_file(), (page, url))

    def test_highlighted_examples(self):
        for name in ("swift", "web", "sink", "tracker", "handbook"):
            page = Path("dist", name + ".html").read_text()
            self.assertIn('class="codehilite"', page, name)
            self.assertIn('<span class=', page, name)

    def test_review_materials(self):
        site = Path("dist")
        self.assertIn('href="vision.html"', (site / "start.html").read_text())
        self.assertIn('id="vision"', (site / "handbook.html").read_text())
        for source in [Path("spec/decisions.md")]:
            self.assertFalse((site / source.name).exists())
            title = source.read_text().splitlines()[0].removeprefix("# ")
            for page in site.glob("*.html"):
                self.assertNotIn(title, page.read_text(), page)
