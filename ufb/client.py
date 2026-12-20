"""Synchronous sender. The caller controls whether network delivery occurs."""

from uuid import UUID, uuid4

import httpx

from .archive import verify
from .model import CHUNK, Note, Progress, Receipt, Submission
from .routes import ROUTES


class Client:
    def __init__(self, base, transport=None):
        self.http = httpx.Client(
            base_url=base, transport=transport, trust_env=False, timeout=30
        )

    def request(self, op, method="GET", id=None, part=None, **kwargs):
        path = ROUTES[op].format(id=UUID(str(id)) if id else None, part=part)
        return self.http.request(method, path, **kwargs).raise_for_status().json()

    def read(self, id):
        return Submission.model_validate(self.request("read", id=id))

    def note(self, id, message):
        note = Note(id=uuid4(), message=message)
        return self.request("addNote", "POST", id=id, json=note.model_dump(mode="json"))

    def send(self, manifest, parts):
        verify(manifest, parts)
        receipt = Receipt.model_validate(
            self.request("submit", "POST", json=manifest.model_dump(mode="json"))
        )
        if receipt.id != manifest.id:
            raise ValueError("Receipt ID mismatch")
        if parts:
            offsets = {p.id: p.offset for p in self.read(receipt.id).transfers}
            for a in manifest.artifacts:
                offset = offsets[a.id]
                while offset < a.size:
                    data = parts[a.id][offset : offset + CHUNK]
                    progress = Progress.model_validate(
                        self.request(
                            "upload",
                            "PUT",
                            receipt.id,
                            a.id,
                            params={"offset": offset},
                            content=data,
                            headers={"Content-Type": "application/octet-stream"},
                        )
                    )
                    if progress.offset != offset + len(data):
                        raise ValueError("Bad receiver offset")
                    offset = progress.offset
        return receipt
