"""Guard the published boundary and examples from accidental drift."""

import gzip
import json
import jsonschema
import yaml
import subprocess
import sys
import tempfile
from html.parser import HTMLParser
from pathlib import Path
from unittest import TestCase

from ufb.model import DESTINATION_SCHEMA, FEEDBACK_SCHEMA, MANIFEST_SCHEMA, SDK, VERSION, Manifest
from ufb.routes import ROUTES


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
            ("First open", ["composer", "draft-fields", "draft-media", "suggestions", "client", "message",
                            "message-editor", "routes", "send-checks"]),
            ("Screenshot or recording", ["collect"]),
            ("Preview scrub", ["privacy"]),
            ("Annotate page", ["visual-feedback"]),
            ("Annotate media", ["media-editor"]),
            ("Cover details", ["mask-editor", "extension"]),
            ("Ask for details", ["form"]),
            ("Design suggestions", ["design-feedback"]),
            ("Prepare annotations", ["annotations"]),
            ("Extension check", ["bridge"]),
            ("Save bundle", ["archive"]),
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

    def test_regenerate(self):
        paths = [
            f"spec/{VERSION}/openapi.json",
            f"spec/{VERSION}/manifest.schema.json",
            f"spec/{VERSION}/feedback.schema.json",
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
                Manifest.model_validate_json(path.read_bytes()).schema_url, MANIFEST_SCHEMA
            )
        self.assertIn("submit", ROUTES)

    def test_manifest_schemas(self):
        def load(url):
            path = Path("dist/spec", VERSION, url.rsplit("/", 1)[1])
            schema = json.loads(path.read_text())
            self.assertEqual(schema["$id"], url)
            return schema

        manifest = load(MANIFEST_SCHEMA)
        front = load(FEEDBACK_SCHEMA)
        _, header, body = Path("examples/feedback.md").read_text().split("---\n", 2)
        fields = yaml.safe_load(header)
        jsonschema.validate(fields, front)
        combined = fields | {"$schema": MANIFEST_SCHEMA, "message": body}
        jsonschema.validate(combined, manifest)
        for obj, schema in [(fields, manifest), (combined, front),
                            (fields | {"message": body}, front),
                            (combined | {"ufb": VERSION}, manifest)]:
            with self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(obj, schema)
        legacy = {"ufb": VERSION, "id": fields["id"], "message": body}
        report = Manifest.model_validate(legacy)
        self.assertEqual(report.model_dump(exclude_none=True)["$schema"], MANIFEST_SCHEMA)
        with self.assertRaises(ValueError):
            Manifest.model_validate(combined | {"ufb": VERSION})

    def test_discovery_schema(self):
        path = Path("dist/spec", VERSION, "destination.schema.json")
        schema = json.loads(path.read_text())
        self.assertEqual(schema["$id"], DESTINATION_SCHEMA)
        self.assertTrue(DESTINATION_SCHEMA.endswith("/" + str(path.relative_to("dist"))))
        example = json.loads(Path("docs/discovery.md").read_text().split("```json")[1].split("```")[0])
        jsonschema.validate(example, schema)
        with self.assertRaises(jsonschema.ValidationError):
            jsonschema.validate(dict(example, **{"$schema": "https://other.example/schema.json"}), schema)

    def test_email_destination(self):
        schema = json.loads(Path("spec", VERSION, "destination.schema.json").read_text())
        validate = jsonschema.Draft202012Validator(schema).validate
        examples = Path("docs/discovery.md").read_text().split("```json")
        server, email = (json.loads(example.split("```")[0]) for example in examples[1:3])
        validate(email)
        validate({**server, "email": "team+bugs@example.org"})
        for change in ({"delivery": []}, {"delivery": None}, {"email": "a@b.co\n"},
                       {"email": "a@b.co,b@b.co"}, {"email": "a@b.co?cc=b@b.co"},
                       {"email": "a..b@example.org"}, {"email": "a" * 65 + "@example.org"}):
            with self.subTest(change=change), self.assertRaises(jsonschema.ValidationError):
                validate({**email, **change})
        with self.assertRaises(jsonschema.ValidationError):
            validate({"$schema": DESTINATION_SCHEMA})

    def test_destination_labels(self):
        schema = json.loads(Path("spec", VERSION, "destination.schema.json").read_text())
        validate = jsonschema.Draft202012Validator(schema).validate
        doc = {"$schema": DESTINATION_SCHEMA, "delivery": [
            {"method": "form", "url": "/feedback", "auth": "none", "accepts": ["text"]},
        ]}
        validate(doc)
        for key in ("organization", "name"):
            validate({**doc, key: "🌳" * 80})
            for value in (None, 1, "", " ", " a", "a ", "a\nb", "\u0000", "a\u0085", "b\u202e", "\u2069x", "🌳" * 81):
                with self.subTest(key=key, value=value), self.assertRaises(jsonschema.ValidationError):
                    validate({**doc, key: value})

    def test_send_checks(self):
        schema = json.loads(Path("spec", VERSION, "destination.schema.json").read_text())
        doc = json.loads(Path("docs/discovery.md").read_text().split("```json")[1].split("```")[0])
        rule, = doc["sendChecks"]
        validate = jsonschema.Draft202012Validator(schema).validate
        for kind in ("image", "video", "file", "message"):
            validate(dict(doc, sendChecks=[dict(id="a", ifMissing=kind, message="Check")]))
        for change in ({"id": "bad id"}, {"id": "a\n"}, {"ifMissing": "camera"},
                       {"message": "a\u0085b"}, {"message": "a\u2028b"}, {"whenContains": "a\u2029b"},
                       {"whenContains": ""}, {"whenContains": "a" * 65},
                       {"message": " "}, {"message": "x\ny"}, {"message": "😀" * 201},
                       {"script": "unexpected"}):
            with self.subTest(change=change), self.assertRaises(jsonschema.ValidationError):
                validate(dict(doc, sendChecks=[dict(rule, **change)]))
        with self.assertRaises(jsonschema.ValidationError):
            validate(dict(doc, sendChecks=[rule] * 17))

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
            self.assertEqual(doc, {"$schema": DESTINATION_SCHEMA, "organization": "Universal Feedback Bus",
                                   "name": "Local docs feedback", "delivery": [{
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
            ("time", {"startMs": 2500, "endMs": 4200}),
            ("time", {"end": "3s"}),
            ("time", {"start": "0", "end": 3}),
            ("page", {"selector": "a", "url": "https://example.org/?token=test"}),
        ]:
            with self.subTest(field=field), self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(
                    {**example, "comments": [{**comment, field: value}]}, schema
                )

    def test_annotation_timestamp_syntax(self):
        schema = json.loads(Path("spec", VERSION, "annotations.schema.json").read_text())
        catalog = json.loads(Path("spec/profiles.json").read_text())
        example = next(row["example"] for row in catalog["profiles"] if row["id"] == "annotations")
        comment = example["comments"][1]
        validator = jsonschema.Draft202012Validator(schema)

        def valid(value):
            timed = dict(comment, time={"start": value})
            return validator.is_valid(dict(example, comments=[timed]))

        for value in [*schema["$defs"]["timestamp"]["examples"], "0", "59:59.99",
                      "100:00:00", "9007199254740991ms"]:
            with self.subTest(value=value):
                self.assertTrue(valid(value))
        for value in [0, "", "-1", "+1", "1.2ms", "1.2345", "2s\n", "2 s", ".5",
                      "1:02", "60:00", "00:60", "1:00:00", "01:60:00", "00:01.0000"]:
            with self.subTest(value=value):
                self.assertFalse(valid(value))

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
        for name in ("swift", "builder", "bundle", "profiles", "delivery", "handbook"):
            page = Path("dist", name + ".html").read_text()
            self.assertIn('class="codehilite"', page, name)
            self.assertIn('<span class=', page, name)

    def test_review_materials(self):
        site = Path("dist")
        self.assertIn('href="vision.html"', (site / "start.html").read_text())
        self.assertIn('id="vision"', (site / "handbook.html").read_text())
        private = [Path(name) for name in ("ADOPTION.md", "HANDOFF.md", "spec/decisions.md")]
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
