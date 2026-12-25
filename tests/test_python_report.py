"""Check the Python SDK against the spec's examples and a disposable receiver."""

import importlib.util
import json
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

import httpx

from ufb.report import InvalidReport, Report, ReportTooLarge, place, read
from ufb.sink import Client, Refused

SPEC = Path("spec")
found = importlib.util.spec_from_file_location("spec_check", SPEC / "check.py")
check = importlib.util.module_from_spec(found)
found.loader.exec_module(check)


class ReportTest(unittest.TestCase):
    def test_spec_examples(self):
        for case in json.loads((SPEC / "examples/cases.json").read_text()):
            with self.subTest(case["name"]):
                if not case["accept"]:
                    with self.assertRaises(InvalidReport):
                        read(check.encode(case))
                    continue
                report = read(check.encode(case))
                self.assertLessEqual(case.get("fields", {}).items(), report.fields.items())
                self.assertEqual(report.later, case.get("waiting", []))

    def test_round_trip(self):
        report = Report.new(subject='Say "no": 2.50 \\ #1\n---\nid: x', app="yes", version=2.5,
                            odd="\u2028\x07é📷", empty="", nested=["a", {"path": "x", "b": "y"}])
        path = report.attach("Bild & Ton [1] 100%.png", b"pixels")
        self.assertEqual(report.attach("bild & ton [1] 100%.PNG", b"more"), "attachments/bild & ton [1] 100% (2).PNG")
        report.add_data("system.json", b"{}")
        report.message = f"Before\n\n{place(path)}\n\nAfter"
        with TemporaryDirectory() as directory:
            saved = Path(directory, "a.ufb")
            report.save(saved)
            with self.assertRaises(FileExistsError):
                report.save(saved)
            copy = read(saved)
        self.assertEqual((copy.message, copy.files), (report.message, report.files))
        self.assertEqual(copy.fields["version"], "2.5")
        self.assertEqual(copy.fields["subject"], report.fields["subject"])
        self.assertEqual(copy.fields["nested"], ["a", {"path": "x", "b": "y"}])
        self.assertNotIn("empty", copy.fields)
        self.assertEqual(copy.pack(), report.pack())
        self.assertEqual(check.blocks(copy.message, list(copy.files))[1]["file"], path)
        with self.assertRaises(ReportTooLarge):
            read(report.pack(), 200)

    def test_names(self):
        report = Report.new("Hi")
        for name, want in {
            "../../etc/passwd": "-..-etc-passwd", "CON.txt": "_CON.txt", "...": "file", "a?.log": "a-.log", "end. .": "end",
        }.items():
            self.assertEqual(report.attach(name, b""), "attachments/" + want)
        self.assertLessEqual(len(report.attach("é" * 300 + ".log", b"").encode()), 255 + len("attachments/"))
        report.pack()
        with self.assertRaises(ValueError):
            report.add_data("../x", b"")

    def test_unchanged_text_is_kept(self):
        source = b"---\nversion:   2.40 # latest\n---\nHi"
        report = read(source)
        self.assertEqual(report.dumps().encode(), source)
        report.fields["app"] = "Board"
        self.assertIn('version: "2.40"', report.dumps())


class SinkTest(unittest.TestCase):
    def test_find(self):
        def find(doc, page="https://1.1.1.1/a?b"):
            def answer(request):
                self.assertEqual(request.url.path, "/.well-known/ufb.json")
                self.assertFalse(request.url.query)
                return httpx.Response(200, text=doc if isinstance(doc, str) else json.dumps(doc))

            return Client(transport=httpx.MockTransport(answer)).find(page)

        site = find({"visibility": "all", "send": {"url": "/in"}, "new": 1})
        self.assertEqual(site, {"send": {"url": "https://1.1.1.1/in"}, "new": 1})
        self.assertEqual(find({"email": "a@example.org"})["email"], "a@example.org")
        for url in ("http://1.1.1.1/", "https://127.0.0.1/", "http://localhost/", "https://10.0.0.1/",
                    "https://[::1]/", "https://169.254.1.1/", "https://a:b@1.1.1.1/", "file:///etc/passwd", 3):
            with self.subTest(url), self.assertRaises(ValueError):
                find({"send": {"url": url}})
        for doc in ("[]", "{", "{}", " " * 40000 + "{}"):
            with self.assertRaises(ValueError):
                find(doc)
        with self.assertRaises(ValueError):
            find({"send": {"url": "/in"}}, "http://1.1.1.1")

    def test_files_follow(self):
        report = Report.new("Hi")
        path = report.attach("big.mov", b"x" * 5000)
        calls = []

        def answer(request):
            calls.append((request.method, request.url.path, request.headers["content-type"]))
            if request.method == "PUT":
                self.assertEqual(request.content, report.files[path])
                return httpx.Response(204)
            self.assertEqual(read(request.content).later, [path])
            return httpx.Response(200, json={"ref": "#1", "report": "/r/1", "uploads": {path: "/up/1", "attachments/x": "/up/2"}})

        site = {"send": {"url": "https://1.1.1.1/in", "maxBytes": 2000, "later": True}}
        with Client(transport=httpx.MockTransport(answer)) as client:
            self.assertEqual(client.send(site, report),
                             {"ref": "#1", "report": "https://1.1.1.1/r/1", "missing": ["attachments/x"]})
            self.assertEqual(calls, [("POST", "/in", "text/markdown"), ("PUT", "/up/1", "application/octet-stream")])
            site["send"]["later"] = False
            with self.assertRaises(ReportTooLarge):
                client.send(site, report)

    def test_answers(self):
        def client(response):
            return Client(transport=httpx.MockTransport(lambda _: response))

        site = {"send": {"url": "https://1.1.1.1/in"}}
        note = Report.new("Hi")
        self.assertEqual(client(httpx.Response(204)).send(site, note), {"missing": []})
        self.assertEqual(client(httpx.Response(200, text="Thanks")).send(site, note), {"missing": []})
        for response in (httpx.Response(413, json={"detail": "Too long"}, headers={"content-type": "application/problem+json"}),
                         httpx.Response(302, headers={"location": "https://example.org"})):
            with self.assertRaises(Refused) as caught:
                client(response).send(site, note)
            self.assertEqual(caught.exception.status, response.status_code)


if __name__ == "__main__":
    unittest.main()
