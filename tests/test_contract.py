"""Guard the published boundary and examples from accidental drift."""

import json
import jsonschema
import subprocess
import sys
import tempfile
from html.parser import HTMLParser
from pathlib import Path
from unittest import TestCase

from ufb.model import DESTINATION_SCHEMA, SDK, VERSION, Manifest
from ufb.routes import ROUTES


class Links(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links = []

    def handle_starttag(self, tag, attrs):
        for name, value in attrs:
            if (
                name in ("src", "href")
                and "://" not in value
                and not value.startswith(("data:", "#"))
            ):
                self.links.append(value.split("#")[0])


class Contract(TestCase):
    def test_regenerate(self):
        paths = [
            "spec/openapi.json",
            "spec/manifest.schema.json",
            "ufb/routes.py",
            "swift/Sources/UFB/Routes.swift",
            "web/routes.js",
        ]
        with tempfile.TemporaryDirectory() as temp:
            for path in paths:
                Path(temp, path).parent.mkdir(exist_ok=True, parents=True)
            subprocess.run(
                [sys.executable, str(Path("contract.py").absolute())],
                cwd=temp,
                check=True,
            )
            for path in paths:
                self.assertEqual(
                    Path(path).read_bytes(), Path(temp, path).read_bytes(), path
                )

    def test_versions(self):
        self.assertEqual(
            json.loads(Path("web/package.json").read_text())["version"], SDK
        )
        self.assertEqual(
            json.loads(Path("extension/manifest.json").read_text())["version"], SDK
        )
        for path in Path("examples").glob("*.json"):
            self.assertEqual(
                Manifest.model_validate_json(path.read_bytes()).ufb, VERSION
            )
        self.assertIn("submit", ROUTES)

    def test_discovery_schema(self):
        path = Path("dist/spec", VERSION, "destination.schema.json")
        schema = json.loads(path.read_text())
        self.assertEqual(schema["$id"], DESTINATION_SCHEMA)
        self.assertTrue(DESTINATION_SCHEMA.endswith("/" + str(path.relative_to("dist"))))
        example = json.loads(Path("docs/discovery.md").read_text().split("```json")[1].split("```")[0])
        jsonschema.validate(example, schema)
        with self.assertRaises(jsonschema.ValidationError):
            jsonschema.validate(dict(example, **{"$schema": "https://other.example/schema.json"}), schema)

    def test_docs_destination(self):
        site = Path("dist")
        static = "<body data-static>" in (site / "index.html").read_text()
        description = site / ".well-known/ufb.json"
        self.assertEqual(description.exists(), static)
        for page in [*site.glob("*.html"), site / "app/index.html"]:
            prefix = "../" if page.parent != site else ""
            link = f'<link rel="ufb" type="application/json" href="{prefix}.well-known/ufb.json">'
            self.assertEqual(page.read_text().count(link), int(static), page)
        if static:
            doc = json.loads(description.read_text())
            schema = json.loads((site / "spec" / VERSION / "destination.schema.json").read_text())
            jsonschema.validate(doc, schema)
            self.assertEqual(doc, {"$schema": DESTINATION_SCHEMA, "delivery": [{
                "url": "http://127.0.0.1:57704/ufb", "method": "resumable",
                "auth": "none", "accepts": ["text", "files"],
            }]})

    def test_profiles(self):
        catalog = json.loads(Path("spec/profiles.json").read_text())
        self.assertEqual(catalog["ufb"], VERSION)
        entries = catalog["profiles"]
        self.assertEqual(len(entries), len({row["id"] for row in entries}))
        for row in entries:
            if "schema" in row:
                schema = json.loads(Path("spec", row["schema"]).read_text())
                jsonschema.validate(
                    row["example"], schema, format_checker=jsonschema.FormatChecker()
                )

    def test_annotation_targets(self):
        schema = json.loads(Path("spec", VERSION, "annotations.schema.json").read_text())
        doc = Path("docs/annotations.md").read_text()
        example = json.loads(doc.split("```json")[1].split("```")[0])
        jsonschema.validate(example, schema)
        comment = example["comments"][0]
        for field, value in [
            ("region", {"x": 0.5, "y": 0.3, "width": 0.1}),
            ("time", {"startMs": -1}),
            ("page", {"selector": "a", "url": "https://example.org/?token=test"}),
        ]:
            with self.subTest(field=field), self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(
                    {**example, "comments": [{**comment, field: value}]}, schema
                )

    def test_review_images(self):
        handbook = Path("dist/handbook.html").read_text()
        self.assertNotIn('src="screens/', handbook)
        self.assertGreaterEqual(handbook.count("data:image/png;base64,"), 7)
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
        for name in ("swift", "builder", "bundle", "profiles", "delivery", "handbook"):
            page = Path("dist", name + ".html").read_text()
            self.assertIn('class="codehilite"', page, name)
            self.assertIn('<span class=', page, name)

    def test_review_materials(self):
        site = Path("dist")
        self.assertIn('href="vision.html"', (site / "start.html").read_text())
        self.assertIn('id="vision"', (site / "handbook.html").read_text())
        private = [Path(name) for name in ("ADOPTION.md", "HANDOFF.md")]
        for source in private:
            self.assertFalse((site / source.name).exists())
            title = source.read_text().splitlines()[0].removeprefix("# ")
            for page in site.glob("*.html"):
                self.assertNotIn(title, page.read_text(), page)

    def test_cli_round_trip(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "one.ufb"
            cmd = [sys.executable, "-m", "ufb"]
            subprocess.run(
                cmd
                + ["pack", path, "--message", "Test", "--file", "examples/note.json"],
                check=True,
            )
            data = json.loads(subprocess.check_output(cmd + ["inspect", path]))
            self.assertEqual(data["message"], "Test")
            self.assertEqual(len(data["artifacts"]), 1)
