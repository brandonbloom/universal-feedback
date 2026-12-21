"""Synthetic SDK tests using in-memory transports and an isolated receiver."""

from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from uuid import uuid4
from zipfile import ZIP_DEFLATED, ZipFile

import httpx
from fastapi.testclient import TestClient

from ufb.archive import compose, pack, review, unpack, verify
from ufb.client import Client
from ufb.model import Capabilities, Note
from ufb.server import create
from ufb.store import SQLiteStore


class PythonSDK(TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        file = self.root / "café.txt"
        file.write_bytes(b"token=sample")
        self.m, self.parts = compose("Try again?", [file])
        self.a = self.m.artifacts[0]
        self.bundle = self.root / "sample.ufb"
        self.receipt = {"id": str(self.m.id), "received": "2026-12-20T12:00:00Z"}
        self.start = {"id": str(self.a.id), "offset": 0, "complete": False}
        self.report = dict(
            self.receipt,
            manifest=self.m.model_dump(mode="json"),
            notes=[],
            transfers=[self.start],
        )

    def client(self, handler):
        return self.enterContext(
            Client("http://testserver", httpx.MockTransport(handler))
        )

    def test_offline_review(self):
        binary = self.root / "image.png"
        binary.write_bytes(b"\0sample")
        pair = compose(files=[self.root / self.a.name, binary])
        pack(self.bundle, *pair)
        self.assertEqual(unpack(self.bundle), pair)
        with self.assertRaises(FileExistsError):
            pack(self.bundle, *pair)
        result = review(*pair)
        self.assertEqual(result["reviewFlags"], ["credential"])
        self.assertEqual(result["checks"][2]["status"], "unchecked")
        self.assertNotIn("sample", str(result))

    def test_invalid_parts_never_leave(self):
        client = self.client(lambda _: self.fail("Unexpected request"))
        for parts in [
            {},
            self.parts | {uuid4(): b"x"},
            {self.a.id: b"x" * self.a.size},
        ]:
            with self.assertRaises(ValueError):
                client.send(self.m, parts)
            with self.assertRaises(ValueError):
                pack(self.bundle, self.m, parts)
            self.assertFalse(self.bundle.exists())
        self.m.artifacts.append(self.a)
        with self.assertRaises(ValueError):
            verify(self.m, self.parts)

    def test_invalid_zip(self):
        raw = self.m.model_dump_json()
        for name, manifest, data, compression in [
            ("other", raw, self.parts[self.a.id], 0),
            ("feedback.yaml", '{"id":"duplicate",' + raw[1:], self.parts[self.a.id], 0),
            ("feedback.yaml", raw, b"x", 0),
            ("feedback.yaml", raw, b"x" * self.a.size, 0),
            ("feedback.yaml", raw, self.parts[self.a.id], ZIP_DEFLATED),
            ("feedback.yaml", " " * 131073, b"x", 0),
        ]:
            with ZipFile(self.bundle, "w", compression=compression) as z:
                z.writestr(name, manifest)
                z.writestr(f"artifacts/{self.a.id}", data)
            with self.assertRaises(ValueError):
                unpack(self.bundle)

    def test_write_only(self):
        m, parts = compose("Hello")
        requests = []

        def handle(request):
            requests.append(request.method)
            return httpx.Response(200, json=dict(self.receipt, id=str(m.id)))

        self.assertEqual(self.client(handle).send(m, parts).id, m.id)
        self.assertEqual(requests, ["POST"])

    def test_capability_limits(self):
        client = self.client(lambda _: self.fail("Unexpected request"))
        for change in [
            {"ufb": "future"},
            {"features": []},
            {"maxBytes": 1},
            {"chunkBytes": 0},
        ]:
            with self.assertRaises(ValueError):
                client.send(self.m, self.parts, capabilities=Capabilities(**change))
        with self.assertRaises(ValueError):
            self.client(lambda _: httpx.Response(200, json={})).capabilities()

    def test_receipt(self):
        for change in [
            {"id": str(uuid4())},
            {"received": ""},
            {"received": "2026-01-01"},
        ]:
            with self.assertRaises(ValueError):
                self.client(
                    lambda _, change=change: httpx.Response(
                        200, json=self.receipt | change
                    )
                ).submit(self.m)

    def test_bad_resume_state_blocks_all_uploads(self):
        other = str(uuid4())
        for change in [
            {"id": other},
            {"manifest": self.report["manifest"] | {"id": other}},
            {"manifest": self.report["manifest"] | {"message": "Changed"}},
            {"transfers": []},
            {"transfers": [self.start, self.start]},
            *(
                {"transfers": [self.start | delta]}
                for delta in [
                    {"id": other},
                    {"offset": -1},
                    {"offset": self.a.size + 1},
                    {"offset": self.a.size},
                    {"complete": True},
                    {"offset": "1"},
                ]
            ),
        ]:

            def handle(request, change=change):
                self.assertEqual(request.method, "GET")
                return httpx.Response(200, json=self.report | change)

            with self.subTest(change=change), self.assertRaises(ValueError):
                self.client(handle).resume(self.m, self.parts)

    def test_bad_ack(self):
        ack = dict(self.start, offset=self.a.size, complete=True)
        for change in [
            {"id": str(uuid4())},
            {"offset": 0},
            {"complete": False},
            {"complete": 1},
        ]:

            def handle(request, change=change):
                return httpx.Response(
                    200, json=self.report if request.method == "GET" else ack | change
                )

            with self.assertRaises(ValueError):
                self.client(handle).resume(self.m, self.parts)

    def test_corrupt_download_and_note(self):
        for body in [b"x" * self.a.size, b"x" * (self.a.size + 1)]:
            with self.assertRaises(ValueError):
                self.client(
                    lambda _, body=body: httpx.Response(200, content=body)
                ).download(self.m.id, self.a)
        with self.assertRaises(ValueError):
            self.client(
                lambda _: httpx.Response(200, json={"id": str(uuid4()), "message": "x"})
            ).note(self.m.id, "x")

    def test_restart_and_follow_up(self):
        server = self.enterContext(
            TestClient(create(SQLiteStore(self.root / "tmp.db")))
        )
        offsets = []

        def handle(request):
            response = server.request(
                request.method,
                str(request.url),
                headers=request.headers,
                content=request.content,
            )
            if request.method == "PUT":
                offsets.append(int(request.url.params["offset"]))
                if len(offsets) == 1:
                    raise httpx.ReadTimeout("Lost acknowledgment")
            return httpx.Response(response.status_code, content=response.content)

        client = self.client(handle)
        caps = client.capabilities()
        self.assertIn("privacy-review", caps.features)
        caps.chunkBytes = 5
        receipt = client.submit(self.m, capabilities=caps)
        self.assertEqual(client.privacy(receipt.id)[1].status, "pending")
        with self.assertRaises(httpx.ReadTimeout):
            client.resume(self.m, self.parts, capabilities=caps)
        client = self.client(handle)
        self.assertEqual(client.send(self.m, self.parts, capabilities=caps), receipt)
        self.assertEqual(client.send(self.m, self.parts), receipt)
        self.assertEqual(offsets, [0, 5, 10])
        self.assertEqual(client.download(receipt.id, self.a), self.parts[self.a.id])
        self.assertEqual(client.privacy(receipt.id)[1].flags, ["credential"])
        note = Note(id=uuid4(), message="Follow-up")
        for _ in range(2):
            self.assertEqual(client.append(receipt.id, note), note)
        self.assertEqual(client.history(1)[0].notes, [note])
        self.assertEqual(client.note(receipt.id, "More")["message"], "More")
        client.excise(receipt.id)
        self.assertEqual(client.history(), [])
