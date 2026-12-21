import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

import jsonschema

from ufb.annotations import MediaComment, annotate
from ufb.archive import compose, pack, unpack
from ufb.model import VERSION


class Annotations(TestCase):
    def test_profile(self):
        with TemporaryDirectory() as root:
            path = Path(root, "clip.mp4")
            path.write_bytes(b"sample")
            draft, parts = compose(files=[path])
            target = draft.artifacts[0].id
            note = MediaComment(target, "Here", (0, 0.5), 0, 250)
            report, files = annotate(draft, parts, [note])
            archive = Path(root, "test.ufb")
            pack(archive, report, files)
            self.assertEqual(unpack(archive)[1], files)
            self.assertNotEqual(report.id, draft.id)
            self.assertEqual(len(parts), 1)
            annotation = report.artifacts[-1]
            self.assertEqual(annotation.profile, "annotations")
            obj = json.loads(files[annotation.id])
            schema = json.loads(Path("spec", VERSION, "annotations.schema.json").read_text())
            jsonschema.validate(obj, schema)
            self.assertEqual(obj["comments"][0]["time"]["end"], "250ms")
            self.assertEqual(obj["comments"][0]["artifactId"], str(target))
            for invalid in [MediaComment(target, " ", (0, 0)), MediaComment(target, "x", (1, 0)),
                            MediaComment(target, "x", start_ms=0, end_ms=0)]:
                with self.assertRaises(ValueError):
                    annotate(draft, parts, [invalid])
