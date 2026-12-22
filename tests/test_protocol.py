import json
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import patch
from uuid import uuid4
from zipfile import ZipFile

import jsonschema
from fastapi.testclient import TestClient

from ufb.model import VERSION
from ufb.archive import compose, pack, unpack
from ufb.privacy import machine_view
from ufb.server import create
from ufb.store import SQLiteStore


class Protocol(TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.db = self.root / "inbox.db"
        self.server = TestClient(create(SQLiteStore(self.db)))
        sample = self.root / "file.txt"
        sample.write_text("abcdef")
        self.manifest, self.data = compose("note", [sample])
        self.payload = self.manifest.model_dump(mode="json")
        self.path = "/ufb/submissions"
        self.read = self.path + "/" + self.payload["id"]
        self.part = self.read + "/artifacts/" + str(self.manifest.artifacts[0].id)

    def send(self):
        return self.server.post(self.path, json=self.payload)

    def upload(self, data, offset=0):
        return self.server.put(
            self.part,
            params={"offset": offset},
            content=data,
            headers={"content-type": "application/octet-stream"},
        )

    def test_docs_form_policy(self):
        (self.root / "dist").mkdir()
        with patch("ufb.server.ROOT", self.root):
            client = TestClient(create(SQLiteStore(self.db)))
        for host in ("localhost:8787", "127.0.0.1:8787", "127.0.0.1:57704"):
            for path in ("/", "/builder.html", "/demo.html", "/app/", "/ufb", "/api/go.html"):
                policy = client.get("http://" + host + path).headers["content-security-policy"]
                allowed = host != "127.0.0.1:57704" and path in ("/", "/builder.html")
                self.assertEqual("http://127.0.0.1:57704/feedback http://127.0.0.1:57704/up/;" in policy, allowed, (host, path))

    def test_media_preview_policy(self):
        site = self.root / "dist"
        (site / "app").mkdir(parents=True)
        (site / "app/index.html").write_text("Studio")
        (site / "demo.html").write_text("Demo")
        with patch("ufb.server.ROOT", self.root):
            client = TestClient(create(SQLiteStore(self.db)))
        for path in ("/app/", "/demo.html"):
            response = client.get(path)
            self.assertEqual(response.status_code, 200)
            self.assertIn("media-src 'self' blob:;", response.headers["content-security-policy"])

    def test_reporting_app(self):
        schema = json.loads(Path("spec", VERSION, "manifest.schema.json").read_text())
        form = json.loads(Path("spec", VERSION, "openapi.json").read_text())["paths"]["/ufb/form"]
        form_schema = form["post"]["requestBody"]["content"]["multipart/form-data"]["schema"]
        report, parts = compose("note", app="Player", reporting_app="🌲" * 120,
                                reporting_app_version="sample@example.org")
        path = self.root / "report.ufb"
        pack(path, report, parts)
        self.assertEqual(unpack(path), (report, parts))
        self.assertIn("email", machine_view(report)["reviewFlags"])
        pair = dict(reportingApp=report.reportingApp, reportingAppVersion=report.reportingAppVersion)
        self.payload.update(pair)
        jsonschema.validate(self.payload, schema)
        jsonschema.validate(dict(message="note", **pair), form_schema)
        self.assertEqual(self.send().status_code, 200)
        stored = self.server.get(self.read).json()["manifest"]
        for key, value in pair.items():
            self.assertEqual(stored[key], value)
            for bad in [None, "", " ", "two\rlines", "x\n", "🌲" * 121, 1, ...]:
                invalid = dict(pair, **{key: bad})
                if bad is ...:
                    del invalid[key]
                payload = self.manifest.model_dump(mode="json") | invalid
                with self.assertRaises(jsonschema.ValidationError):
                    jsonschema.validate(payload, schema)
                with self.assertRaises(jsonschema.ValidationError):
                    jsonschema.validate(dict(message="note", **invalid), form_schema)
                with self.assertRaises(ValueError):
                    type(report).model_validate(payload)

    def test_subject(self):
        schema = json.loads(Path("spec", VERSION, "manifest.schema.json").read_text())
        self.payload.update(subject="Playback stopped", subjectSource="generated")
        jsonschema.validate(self.payload, schema)
        report = type(self.manifest).model_validate(self.payload)
        legacy = dict(self.payload)
        legacy["title"] = legacy.pop("subject")
        legacy["titleSource"] = legacy.pop("subjectSource")
        self.assertEqual(type(report).model_validate(legacy), report)
        with self.assertRaises(ValueError):
            type(report).model_validate(dict(legacy, subject="Other"))
        path = self.root / "subject.ufb"
        pack(path, report, self.data)
        self.assertEqual(unpack(path), (report, self.data))
        for subject in [None, "", " ", "two\nlines", "x" * 121]:
            invalid = dict(self.payload, subject=subject)
            with self.assertRaises(jsonschema.ValidationError):
                jsonschema.validate(invalid, schema)
            with self.assertRaises(ValueError):
                type(report).model_validate(invalid)

    def test_schema_and_invalid(self):
        schema = json.loads(Path("spec", VERSION, "manifest.schema.json").read_text())
        jsonschema.validate(self.payload, schema)
        for path in Path("examples").glob("*.json"):
            jsonschema.validate(json.loads(path.read_text()), schema)
        for changes in [
            {"message": None, "artifacts": []},
            {"ufb": "future"},
            {"message": "  "},
            {"extra": "bad"},
            {"artifacts": self.payload["artifacts"] * 2},
        ]:
            self.assertEqual(
                self.server.post(self.path, json=self.payload | changes).status_code,
                422,
            )
        self.assertEqual(
            self.server.post(
                self.path,
                json=self.payload,
                headers={"origin": "https://outside.example"},
            ).status_code,
            403,
        )

    def test_concurrency(self):
        with ThreadPoolExecutor(4) as ex:
            results = list(ex.map(lambda _: self.send().json(), range(6)))
        self.assertTrue(all(r == results[0] for r in results))
        self.assertEqual(len(self.server.get(self.path).json()), 1)
        self.payload["message"] = "different"
        self.assertEqual(self.send().status_code, 409)

    def test_transfer_restart(self):
        self.assertEqual(self.send().status_code, 200)
        self.assertEqual(self.upload(b"abc").json()["offset"], 3)
        self.assertEqual(self.server.get(self.part).status_code, 409)
        self.server = TestClient(create(SQLiteStore(self.db)))
        self.assertEqual(self.server.get(self.read).json()["transfers"][0]["offset"], 3)
        self.assertEqual(self.upload(b"abc").status_code, 409)
        self.assertEqual(self.upload(b"xxx", 3).status_code, 422)
        self.assertTrue(self.upload(b"abcdef").json()["complete"])
        self.assertEqual(self.server.get(self.part).content, b"abcdef")

    def test_notes_excision(self):
        self.send()
        self.upload(b"abc")
        note = {"id": str(uuid4()), "message": "follow-up"}
        for _ in range(2):
            self.assertEqual(
                self.server.post(self.read + "/notes", json=note).status_code, 200
            )
        self.assertEqual(len(self.server.get(self.read).json()["notes"]), 1)
        self.assertEqual(self.server.delete(self.read).status_code, 204)
        self.assertEqual(self.send().status_code, 410)
        self.assertEqual(self.upload(b"def", 3).status_code, 410)
        self.assertEqual(self.server.get(self.path).json(), [])
        self.assertNotIn(b"follow-up", self.db.read_bytes())

    def test_offline(self):
        file = self.root / "test.ufb"
        pack(file, self.manifest, self.data)
        self.assertEqual(unpack(file), (self.manifest, self.data))
        with ZipFile(file, "a") as z:
            z.writestr("../escape", "bad")
        with self.assertRaises(ValueError):
            unpack(file)

    def test_privacy(self):
        m, _ = compose("Bearer abc123456789 token=example")
        view = machine_view(m)
        self.assertEqual(view["reviewFlags"], ["authorization", "credential"])
        self.assertNotIn("example", str(view))
