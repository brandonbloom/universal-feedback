"""Synchronous UFB delivery and optional receiver operations."""

from datetime import datetime, timedelta
from uuid import UUID, uuid4

import httpx
from pydantic import TypeAdapter

from .archive import _encode, _verified_manifest, _verify_part, verify
from .model import (
    CHUNK,
    VERSION,
    Artifact,
    Capabilities,
    Manifest,
    Note,
    PrivacyCheck,
    Progress,
    Receipt,
    Submission,
)
from .routes import ROUTES


def _check_receipt(receipt, expected):
    if receipt.id != expected:
        raise ValueError("Receipt ID mismatch")
    if datetime.fromisoformat(receipt.received).utcoffset() != timedelta(0):
        raise ValueError("Expected UTC receipt time")


def _check_submission(report, expected):
    _check_receipt(report, expected)
    if report.manifest.id != expected:
        raise ValueError("Manifest ID mismatch")
    sizes = {a.id: a.size for a in report.manifest.artifacts}
    for transfer in report.transfers:
        size = sizes.pop(transfer.id, None)
        if size is None or not 0 <= transfer.offset <= size:
            raise ValueError("Invalid transfer ID or offset")
        if transfer.complete != (transfer.offset == size):
            raise ValueError("Inconsistent completion flag")
    if sizes:
        raise ValueError("Missing transfer")


def _chunk_size(manifest, capabilities):
    if capabilities is None:
        return CHUNK
    if capabilities.ufb != VERSION:
        raise ValueError("Unsupported receiver draft")
    if manifest.artifacts and "offset-upload" not in capabilities.features:
        raise ValueError("Receiver lacks offset-upload")
    if sum(a.size for a in manifest.artifacts) > capabilities.maxBytes:
        raise ValueError("Receiver evidence limit exceeded")
    if manifest.artifacts and capabilities.chunkBytes <= 0:
        raise ValueError("Invalid receiver chunk limit")
    return min(CHUNK, capabilities.chunkBytes)


class Client:
    """Connect to one trusted receiver. Use as a context manager or call close()."""

    def __init__(self, base, transport=None):
        self.http = httpx.Client(
            base_url=base, transport=transport, trust_env=False, timeout=30
        )

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()

    def close(self):
        """Release the HTTP connection pool."""
        self.http.close()

    def _response(self, op, method="GET", id=None, part=None, **kwargs):
        path = ROUTES[op].format(
            id=UUID(str(id)) if id else None, part=UUID(str(part)) if part else None
        )
        response = self.http.request(method, path, **kwargs).raise_for_status()
        if response.status_code != (204 if op == "excise" else 200):
            raise ValueError("Unexpected receiver status")
        return response

    def request(self, op, method="GET", id=None, part=None, **kwargs):
        """Call a generated JSON route without validating its response model."""
        return self._response(op, method, id, part, **kwargs).json()

    def capabilities(self) -> Capabilities:
        """Discover version, limits and features without sending a report."""
        caps = Capabilities.model_validate_json(
            self._response("capabilities").content, strict=True
        )
        if not {"ufb", "features", "maxBytes", "chunkBytes"} <= caps.model_fields_set:
            raise ValueError("Incomplete capabilities")
        return caps

    def read(self, id) -> Submission:
        """Fetch a report and check its identity and complete transfer inventory."""
        report = Submission.model_validate_json(
            self._response("read", id=id).content, strict=True
        )
        _check_submission(report, UUID(str(id)))
        return report

    def history(self, limit=50) -> list[Submission]:
        """List recent submissions visible to this receiver account."""
        if type(limit) is not int or not 1 <= limit <= 100:
            raise ValueError("Expected a limit from 1 through 100")
        response = self._response("history", params={"limit": limit})
        reports = TypeAdapter(list[Submission]).validate_json(
            response.content, strict=True
        )
        for report in reports:
            _check_submission(report, report.id)
        return reports

    def privacy(self, id) -> list[PrivacyCheck]:
        """Fetch receiver screening results, including pending and unchecked evidence."""
        response = self._response("privacy", id=id)
        return TypeAdapter(list[PrivacyCheck]).validate_json(
            response.content, strict=True
        )

    def append(self, id, note: Note) -> Note:
        """Post a follow-up and verify its echo. Reuse the same Note on retry."""
        result = self.request(
            "addNote", "POST", id=id, json=note.model_dump(mode="json")
        )
        if Note.model_validate(result) != note:
            raise ValueError("Note acknowledgment mismatch")
        return note

    def note(self, id, message):
        """Append a new note and return its JSON-compatible dictionary."""
        return self.append(id, Note(id=uuid4(), message=message)).model_dump(
            mode="json"
        )

    def submit(self, manifest: Manifest, *, capabilities=None) -> Receipt:
        """Post only the declaration. Keep identical evidence available for resume()."""
        data = _encode(manifest)
        _chunk_size(manifest, capabilities)
        return self._post(manifest.id, data)

    def _post(self, id, data):
        response = self._response(
            "submit", "POST", content=data, headers={"Content-Type": "application/json"}
        )
        receipt = Receipt.model_validate_json(response.content, strict=True)
        _check_receipt(receipt, id)
        return receipt

    def send(self, manifest, parts, *, capabilities=None) -> Receipt:
        """Verify locally, submit and finish uploads. Retry with the unchanged pair."""
        data = _verified_manifest(manifest, parts)
        chunk = _chunk_size(manifest, capabilities)
        receipt = self._post(manifest.id, data)
        self._resume(manifest, parts, chunk, receipt)
        return receipt

    def resume(self, manifest, parts, *, capabilities=None):
        """Verify local evidence and continue an accepted declaration without reposting."""
        verify(manifest, parts)
        self._resume(manifest, parts, _chunk_size(manifest, capabilities))

    def _resume(self, manifest, parts, chunk, receipt=None):
        if not manifest.artifacts:
            return
        report = self.read(manifest.id)
        if report.manifest != manifest or (
            receipt and report.received != receipt.received
        ):
            raise ValueError("Receiver record differs from accepted declaration")
        offsets = {p.id: p.offset for p in report.transfers}
        for a in manifest.artifacts:
            offset = offsets[a.id]
            while offset < a.size:
                data = parts[a.id][offset : offset + chunk]
                response = self._response(
                    "upload",
                    "PUT",
                    manifest.id,
                    a.id,
                    params={"offset": offset},
                    content=data,
                    headers={"Content-Type": "application/octet-stream"},
                )
                progress = Progress.model_validate_json(response.content, strict=True)
                offset += len(data)
                if progress != Progress(
                    id=a.id, offset=offset, complete=offset == a.size
                ):
                    raise ValueError("Invalid transfer acknowledgment")

    def download(self, id, artifact: Artifact) -> bytes:
        """Download one artifact and check against its trusted local declaration."""
        path = ROUTES["download"].format(id=UUID(str(id)), part=artifact.id)
        with self.http.stream("GET", path) as response:
            response.raise_for_status()
            if response.status_code != 200:
                raise ValueError("Expected a complete download")
            data = bytearray()
            for block in response.iter_bytes(CHUNK):
                if len(data) + len(block) > artifact.size:
                    raise ValueError("Oversized download")
                data.extend(block)
        _verify_part(artifact, data)
        return bytes(data)

    def excise(self, id):
        """Request irreversible removal from this receiver only."""
        self._response("excise", "DELETE", id=id)
