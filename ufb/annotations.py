"""Prepare a portable annotation artifact for a reviewed selection of media."""

import json
from dataclasses import dataclass
from hashlib import sha256
from uuid import UUID, uuid4

from .model import Artifact, Manifest, SCHEMA_ROOT


@dataclass(frozen=True)
class MediaComment:
    """A point in a displayed frame, an instant or a half-open range."""

    artifact_id: UUID
    comment: str
    point: tuple[float, float] | None = None
    start_ms: int | None = None
    end_ms: int | None = None

    def _entry(self, kinds):
        kind = kinds.get(self.artifact_id)
        if kind not in ("image", "video", "audio"):
            raise ValueError("Expected an attached media target")
        if not isinstance(self.comment, str) or not self.comment.strip() or len(self.comment) > 4096:
            raise ValueError("Invalid comment")
        entry = {"id": str(uuid4()), "artifactId": str(self.artifact_id), "comment": self.comment}
        if self.point is not None:
            x, y = self.point
            if kind == "audio" or not all(type(v) in (float, int) and 0 <= v < 1 for v in (x, y)):
                raise ValueError("Invalid media point")
            entry["region"] = {"x": x, "y": y}
        if self.start_ms is not None or self.end_ms is not None:
            start, end = self.start_ms, self.end_ms
            if kind == "image" or type(start) is not int or not 0 <= start < 2**53:
                raise ValueError("Invalid media start")
            entry["time"] = {"start": f"{start}ms"}
            if end is not None:
                if type(end) is not int or not start < end < 2**53:
                    raise ValueError("Invalid media end")
                entry["time"]["end"] = f"{end}ms"
        return entry


def annotate(manifest: Manifest, parts: dict, comments: list[MediaComment]):
    """Return a fresh submission with comments bound to the selected artifact IDs."""
    if not 1 <= len(comments) <= 256:
        raise ValueError("Expected 1 to 256 comments")
    kinds = {a.id: a.mediaType.split("/")[0] for a in manifest.artifacts}
    if set(kinds) != set(parts):
        raise ValueError("Missing or extra files")
    data = json.dumps({
        "$schema": f"{SCHEMA_ROOT}/annotations.schema.json",
        "comments": [comment._entry(kinds) for comment in comments],
    }, ensure_ascii=False).encode()
    file = Artifact(id=uuid4(), name="annotations.json", mediaType="application/json",
                    profile="annotations", size=len(data), sha256=sha256(data).hexdigest())
    result = manifest.model_dump(by_alias=True, exclude_none=True)
    result.update(id=uuid4(), artifacts=[*manifest.artifacts, file])
    return Manifest.model_validate(result), {**parts, file.id: data}
