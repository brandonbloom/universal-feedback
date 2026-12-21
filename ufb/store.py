"""Single-workspace adapter. IDs are retry keys, never authorization credentials."""

import json
import sqlite3
from contextlib import contextmanager
from datetime import UTC, datetime
from hashlib import sha256
from typing import Protocol

from .model import Artifact, Manifest, Note, Progress, Receipt, Submission
from .privacy import check_file, findings, machine_view
from .model import PrivacyCheck


class Missing(Exception):
    pass


class Gone(Exception):
    pass


class Conflict(Exception):
    pass


class Integrity(Exception):
    pass


class Store(Protocol):
    def accept(self, manifest: Manifest) -> Receipt: ...
    def read(self, key: str) -> Submission: ...
    def recent(self, limit: int) -> list[Submission]: ...
    def append(self, key: str, note: Note) -> Note: ...
    def upload(self, key: str, part: str, offset: int, data: bytes) -> Progress: ...
    def download(self, key: str, part: str) -> tuple[Artifact, bytes]: ...
    def privacy(self, key: str) -> list[PrivacyCheck]: ...
    def excise(self, key: str) -> None: ...


def now():
    return datetime.now(UTC).isoformat()


class SQLiteStore:
    def __init__(self, path):
        self.path = path
        with self.db() as db:
            db.executescript("""
            CREATE TABLE IF NOT EXISTS inbox(id TEXT PRIMARY KEY, received TEXT, manifest TEXT, erased TEXT, projection TEXT);
            CREATE TABLE IF NOT EXISTS notes(parent TEXT,id TEXT,body TEXT,PRIMARY KEY(parent,id));
            CREATE TABLE IF NOT EXISTS chunks(parent TEXT,part TEXT,start INTEGER,data BLOB,
                PRIMARY KEY(parent,part,start));
            """)

    @contextmanager
    def db(self, write=False):
        conn = sqlite3.connect(self.path)
        try:
            with conn:
                conn.execute("PRAGMA secure_delete=ON")
                conn.execute("BEGIN IMMEDIATE" if write else "BEGIN")
                yield conn
        finally:
            conn.close()

    def accept(self, manifest):
        key = str(manifest.id)
        with self.db(True) as db:
            db.execute(
                "INSERT OR IGNORE INTO inbox VALUES(?,?,?,NULL,?)",
                (
                    key,
                    now(),
                    manifest.model_dump_json(),
                    json.dumps(machine_view(manifest)),
                ),
            )
            stored, received = self._get(db, key)
            if stored != manifest:
                raise Conflict
            return Receipt(id=key, received=received)

    def _get(self, db, key):
        row = db.execute(
            "SELECT manifest,received FROM inbox WHERE id=?", (key,)
        ).fetchone()
        if not row:
            raise Missing
        if not row[0]:
            raise Gone
        return Manifest.model_validate_json(row[0]), row[1]

    def _offset(self, db, key, part):
        return db.execute(
            "SELECT coalesce(max(start+length(data)),0) FROM chunks WHERE parent=? AND part=?",
            (key, part),
        ).fetchone()[0]

    def _view(self, db, key):
        manifest, received = self._get(db, key)
        transfers = []
        for a in manifest.artifacts:
            offset = self._offset(db, key, str(a.id))
            transfers.append(
                Progress(id=a.id, offset=offset, complete=offset == a.size)
            )
        notes = [
            Note(id=i, message=m)
            for i, m in db.execute(
                "SELECT id,body FROM notes WHERE parent=? ORDER BY rowid", (key,)
            )
        ]
        return Submission(
            id=key,
            received=received,
            manifest=manifest,
            transfers=transfers,
            notes=notes,
        )

    def read(self, key):
        with self.db() as db:
            return self._view(db, key)

    def recent(self, limit):
        with self.db() as db:
            return [
                self._view(db, i)
                for (i,) in db.execute(
                    "SELECT id FROM inbox WHERE erased IS NULL ORDER BY rowid DESC LIMIT ?",
                    (limit,),
                )
            ]

    def privacy(self, key):
        with self.db() as db:
            report = self._view(db, key)
            checks = machine_view(report.manifest)["checks"]
            for i, (artifact, transfer) in enumerate(
                zip(report.manifest.artifacts, report.transfers), 1
            ):
                if transfer.complete:
                    data = b"".join(self._chunks(db, key, str(artifact.id)))
                    checks[i] = check_file(i, artifact, data)
            for i, note in enumerate(report.notes, 1):
                checks.append(
                    PrivacyCheck(
                        location="note",
                        index=i,
                        status="screened",
                        flags=findings(note.message),
                    )
                )
            return [PrivacyCheck.model_validate(check) for check in checks]

    def append(self, key, note):
        with self.db(True) as db:
            self._get(db, key)
            db.execute(
                "INSERT OR IGNORE INTO notes VALUES(?,?,?)",
                (key, str(note.id), note.message),
            )
            if (
                db.execute(
                    "SELECT body FROM notes WHERE parent=? AND id=?",
                    (key, str(note.id)),
                ).fetchone()[0]
                != note.message
            ):
                raise Conflict
            return note

    def _artifact(self, db, key, part):
        for a in self._get(db, key)[0].artifacts:
            if str(a.id) == part:
                return a
        raise Missing

    def _chunks(self, db, key, part):
        for (data,) in db.execute(
            "SELECT data FROM chunks WHERE parent=? AND part=? ORDER BY start",
            (key, part),
        ):
            yield data

    def upload(self, key, part, offset, data):
        with self.db(True) as db:
            a = self._artifact(db, key, part)
            end = offset + len(data)
            if offset != self._offset(db, key, part) or not data or end > a.size:
                raise Conflict
            db.execute("INSERT INTO chunks VALUES(?,?,?,?)", (key, part, offset, data))
            if end == a.size:
                digest = sha256()
                for chunk in self._chunks(db, key, part):
                    digest.update(chunk)
                if digest.hexdigest() != a.sha256:
                    db.execute(
                        "DELETE FROM chunks WHERE parent=? AND part=?", (key, part)
                    )
                else:
                    return Progress(id=a.id, offset=end, complete=True)
            else:
                return Progress(id=a.id, offset=end, complete=False)
        raise Integrity

    def download(self, key, part):
        with self.db() as db:
            a = self._artifact(db, key, part)
            if self._offset(db, key, part) != a.size:
                raise Conflict
            return a, b"".join(self._chunks(db, key, part))

    def excise(self, key):
        with self.db(True) as db:
            if not db.execute("SELECT id FROM inbox WHERE id=?", (key,)).fetchone():
                raise Missing
            db.execute(
                "UPDATE inbox SET manifest=NULL,projection=NULL,erased=? WHERE id=? AND erased IS NULL",
                (now(), key),
            )
            db.execute("DELETE FROM chunks WHERE parent=?", (key,))
            db.execute("DELETE FROM notes WHERE parent=?", (key,))
