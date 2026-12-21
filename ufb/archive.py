"""Create, review and verify complete JSON bundles locally without extracting paths."""

import json
from hashlib import sha256
from mimetypes import guess_type
from pathlib import Path
from uuid import uuid4
from zipfile import ZIP_STORED, BadZipFile, ZipFile

from .model import LIMIT, VERSION, Artifact, Manifest
from .privacy import machine_view

_MAX_MANIFEST = 128 * 1024


def compose(message=None, files=(), app=None):
    """Snapshot explicitly selected files and return a fresh manifest and UUID-keyed bytes."""
    artifacts, parts = [], {}
    remaining = LIMIT
    for path in map(Path, files):
        if len(artifacts) >= 16:
            raise ValueError("Too many files")
        if not path.is_file() or path.stat().st_size > remaining:
            raise ValueError("Expected a regular file within the evidence budget")
        with path.open("rb") as source:
            data = source.read(remaining + 1)
        remaining -= len(data)
        if remaining < 0:
            raise ValueError("Files too large")
        a = Artifact(
            id=uuid4(),
            name=path.name,
            size=len(data),
            mediaType=guess_type(path.name)[0] or "application/octet-stream",
            sha256=sha256(data).hexdigest(),
        )
        artifacts.append(a)
        parts[a.id] = data
    manifest = Manifest(
        ufb=VERSION, id=uuid4(), app=app, message=message, artifacts=artifacts
    )
    _encode(manifest)
    return manifest, parts


def _encode(manifest):
    # Revalidate mutable models at the boundary, including nested artifacts.
    data = manifest.model_dump_json(exclude_none=True).encode()
    if len(data) > _MAX_MANIFEST:
        raise ValueError("Oversized manifest")
    Manifest.model_validate_json(data, strict=True)
    return data


def _verify_part(artifact, data):
    if len(data) != artifact.size or sha256(data).hexdigest() != artifact.sha256:
        raise ValueError("Evidence integrity check failed")


def _verified_manifest(manifest, parts):
    data = _encode(manifest)
    if set(parts) != {a.id for a in manifest.artifacts}:
        raise ValueError("Missing or undeclared evidence")
    for a in manifest.artifacts:
        _verify_part(a, parts[a.id])
    return data


def verify(manifest, parts):
    """Raise ValueError unless the declaration, inventory, sizes and digests agree."""
    _verified_manifest(manifest, parts)


def review(manifest, parts):
    """Return category-only local checks for a verified bundle without changing it."""
    verify(manifest, parts)
    return machine_view(manifest, parts)


def pack(path, manifest, parts):
    """Write a verified stored ZIP to a new path, refusing to overwrite a file."""
    data = _verified_manifest(manifest, parts)
    with ZipFile(path, "x", compression=ZIP_STORED) as z:
        z.writestr("manifest.json", data)
        for a in manifest.artifacts:
            z.writestr(f"artifacts/{a.id}", parts[a.id])


def _unique_keys(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("Duplicate JSON key")
    return result


def unpack(path):
    """Read a complete stored ZIP into memory and verify it before returning the pair."""
    if Path(path).stat().st_size > LIMIT + 2 * _MAX_MANIFEST:
        raise ValueError("Oversized archive")
    try:
        with ZipFile(path) as z:
            return _read_bundle(z)
    except (BadZipFile, RecursionError) as exc:
        raise ValueError("Invalid bundle") from exc


def _read_bundle(z):
    entries = z.infolist()
    names = set(z.namelist())
    if len(entries) != len(names) or "manifest.json" not in names:
        raise ValueError("Duplicate entry or missing manifest")
    if len(entries) > 17 or any(
        i.compress_type != ZIP_STORED
        or i.compress_size != i.file_size
        or i.orig_filename != i.filename
        or i.flag_bits & 1
        for i in entries
    ):
        raise ValueError("Unsupported ZIP")
    if z.getinfo("manifest.json").file_size > _MAX_MANIFEST:
        raise ValueError("Oversized manifest")
    raw = z.read("manifest.json").decode("utf-8")
    manifest = Manifest.model_validate(json.loads(raw, object_pairs_hook=_unique_keys))
    expected = {f"artifacts/{a.id}": a for a in manifest.artifacts}
    if names != {"manifest.json", *expected}:
        raise ValueError("Missing or extra entry")
    if any(z.getinfo(name).file_size != a.size for name, a in expected.items()):
        raise ValueError("Evidence size mismatch")
    parts = {a.id: z.read(name) for name, a in expected.items()}
    verify(manifest, parts)
    return manifest, parts
