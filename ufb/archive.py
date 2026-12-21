"""Create, review and verify complete YAML bundles locally without extracting paths."""

import json
from hashlib import sha256
from mimetypes import guess_type
from pathlib import Path
from uuid import uuid4
from zipfile import ZIP_STORED, BadZipFile, ZipFile

import yaml
from pydantic.experimental.missing_sentinel import MISSING

from .model import LIMIT, MANIFEST_SCHEMA, Artifact, Manifest
from .privacy import machine_view

_MAX_MANIFEST = 128 * 1024


def compose(message=None, files=(), app=None, *, subject=None, subject_source=None,
            reporting_app=MISSING, reporting_app_version=MISSING):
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
        **{"$schema": MANIFEST_SCHEMA}, id=uuid4(), app=app, message=message, subject=subject,
        reportingApp=reporting_app, reportingAppVersion=reporting_app_version,
        subjectSource=subject_source, artifacts=artifacts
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
    _verified_manifest(manifest, parts)
    data = encode_yaml(manifest)
    with ZipFile(path, "x", compression=ZIP_STORED) as z:
        z.writestr("feedback.yaml", data)
        for a in manifest.artifacts:
            z.writestr(f"artifacts/{a.id}", parts[a.id])


def encode_yaml(manifest):
    """Emit a single mapping with one optional sequence of flat records."""
    obj = manifest.model_dump(mode="json", exclude_none=True)
    artifacts = obj.pop("artifacts")
    def field(key, value):
        text = json.dumps(value, ensure_ascii=False)
        for char in ("\u0085", "\u2028", "\u2029"):
            text = text.replace(char, "\\u%04x" % ord(char))
        return f"{key}: {text}"
    lines = [field(k, v) for k,v in obj.items()]
    lines.append("artifacts:" if artifacts else "artifacts: []")
    for item in artifacts:
        for i,(key,value) in enumerate(item.items()):
            lines.append(("  - " if i == 0 else "    ") + field(key,value))
    data = ("\n".join(lines)+"\n").encode()
    if len(data)>_MAX_MANIFEST:
        raise ValueError("Oversized YAML manifest")
    return data


class _Loader(yaml.SafeLoader):
    def compose_node(self, parent, index):
        event = self.peek_event()
        if event.anchor or event.tag:
            raise ValueError("Unsupported YAML anchor, alias or tag")
        return super().compose_node(parent, index)

    def construct_mapping(self, node, deep=False):
        keys = [k.value for k, _ in node.value]
        if any(not isinstance(k, str) for k in keys) or len(keys) != len(set(keys)) or "<<" in keys:
            raise ValueError("Invalid YAML key")
        return super().construct_mapping(node, deep)


def unpack(path):
    """Read a complete stored ZIP into memory and verify it before returning the pair."""
    if Path(path).stat().st_size > LIMIT + 2 * _MAX_MANIFEST:
        raise ValueError("Oversized archive")
    try:
        with ZipFile(path) as z:
            return _read_bundle(z)
    except (BadZipFile, RecursionError, yaml.YAMLError) as exc:
        raise ValueError("Invalid bundle") from exc


def _read_bundle(z):
    entries = z.infolist()
    names = set(z.namelist())
    if len(entries) != len(names) or "feedback.yaml" not in names:
        raise ValueError("Duplicate entry or missing manifest")
    if len(entries) > 17 or any(
        i.compress_type != ZIP_STORED
        or i.compress_size != i.file_size
        or i.orig_filename != i.filename
        or i.flag_bits & 1
        for i in entries
    ):
        raise ValueError("Unsupported ZIP")
    if z.getinfo("feedback.yaml").file_size > _MAX_MANIFEST:
        raise ValueError("Oversized manifest")
    raw = z.read("feedback.yaml").decode("utf-8")
    manifest = Manifest.model_validate(yaml.load(raw, Loader=_Loader))
    expected = {f"artifacts/{a.id}": a for a in manifest.artifacts}
    if names != {"feedback.yaml", *expected}:
        raise ValueError("Missing or extra entry")
    if any(z.getinfo(name).file_size != a.size for name, a in expected.items()):
        raise ValueError("Evidence size mismatch")
    parts = {a.id: z.read(name) for name, a in expected.items()}
    verify(manifest, parts)
    return manifest, parts
