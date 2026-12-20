"""Portable stored ZIP. Never extract archive paths onto the filesystem."""

from hashlib import sha256
from mimetypes import guess_type
from pathlib import Path
from uuid import uuid4
from zipfile import ZIP_STORED, ZipFile

from .model import LIMIT, VERSION, Artifact, Manifest


def compose(message=None, files=(), app=None):
    artifacts, parts = [], {}
    for path in map(Path, files):
        if path.stat().st_size > LIMIT - sum(map(len, parts.values())):
            raise ValueError("Files too large")
        data = path.read_bytes()
        a = Artifact(
            id=uuid4(),
            name=path.name,
            size=len(data),
            mediaType=guess_type(path.name)[0] or "application/octet-stream",
            sha256=sha256(data).hexdigest(),
        )
        artifacts.append(a)
        parts[a.id] = data
    return Manifest(
        ufb=VERSION, id=uuid4(), app=app, message=message, artifacts=artifacts
    ), parts


def pack(path, manifest, parts):
    verify(manifest, parts)
    with ZipFile(path, "x", compression=ZIP_STORED) as z:
        z.writestr(
            "manifest.json", manifest.model_dump_json(exclude_none=True, indent=2)
        )
        for a in manifest.artifacts:
            z.writestr(f"artifacts/{a.id}", parts[a.id])


def verify(manifest, parts):
    for a in manifest.artifacts:
        data = parts[a.id]
        if len(data) != a.size or sha256(data).hexdigest() != a.sha256:
            raise ValueError("Evidence integrity check failed")


def unpack(path):
    if Path(path).stat().st_size > LIMIT + 262144:
        raise ValueError("Oversized archive")
    with ZipFile(path) as z:
        entries = z.infolist()
        if len(entries) > 17 or any(
            i.compress_type != ZIP_STORED or i.flag_bits & 1 for i in entries
        ):
            raise ValueError("Unsupported ZIP")
        if z.getinfo("manifest.json").file_size > 131072:
            raise ValueError("Oversized manifest")
        manifest = Manifest.model_validate_json(z.read("manifest.json"))
        expected = {"manifest.json"} | {f"artifacts/{a.id}" for a in manifest.artifacts}
        if len(entries) != len(expected) or set(z.namelist()) != expected:
            raise ValueError("Missing, duplicate or extra entry")
        parts = {a.id: z.read(f"artifacts/{a.id}") for a in manifest.artifacts}
        verify(manifest, parts)
        return manifest, parts
