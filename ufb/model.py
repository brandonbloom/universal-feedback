"""Wire types shared by the receiver and offline tools. No storage or network."""

from typing import Annotated, Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, StringConstraints, model_validator
from pydantic.experimental.missing_sentinel import MISSING

ReportingLabel = Annotated[
    str,
    StringConstraints(min_length=1, max_length=120, pattern=r"^[^\r\n]*\S[^\r\n]*$"),
    # Some JSON Schema engines let $ match before a final newline.
    Field(json_schema_extra={"not": {"pattern": r"[\r\n]"}}),
]
REPORTING_PAIR = {"reportingApp": ["reportingAppVersion"], "reportingAppVersion": ["reportingApp"]}

VERSION = "2026.12.20"
SCHEMA_ROOT = f"https://brandonbloom.github.io/universal-feedback/spec/{VERSION}"
DESTINATION_SCHEMA = f"{SCHEMA_ROOT}/destination.schema.json"
MANIFEST_SCHEMA = f"{SCHEMA_ROOT}/manifest.schema.json"
FEEDBACK_SCHEMA = f"{SCHEMA_ROOT}/feedback.schema.json"
SDK = "0.1.0"
CHUNK = 1024 * 1024
LIMIT = 128 * CHUNK
Label = Annotated[str, StringConstraints(min_length=1, max_length=128, pattern=r"\S")]
Message = Annotated[
    str, StringConstraints(min_length=1, max_length=16384, pattern=r"\S")
]


class Record(BaseModel):
    model_config = ConfigDict(extra="forbid")


class Artifact(Record):
    id: UUID
    name: Label
    mediaType: Annotated[
        str, StringConstraints(pattern=r"^[a-z0-9.+-]+/[a-z0-9.+-]+$", max_length=128)
    ]
    size: int = Field(gt=0, le=LIMIT, strict=True)
    sha256: str = Field(pattern=r"^[0-9a-f]{64}$")
    profile: Label = "file"
    source: Label | None = None


class Manifest(Record):
    schema_url: Literal[MANIFEST_SCHEMA] = Field(alias="$schema")
    id: UUID
    message: Message | None = None
    subject: str | None = Field(default=None, min_length=1, max_length=120, pattern=r"^[^\r\n]*\S[^\r\n]*$")
    subjectSource: Literal["generated"] | None = None
    reportingApp: ReportingLabel | MISSING = MISSING
    reportingAppVersion: ReportingLabel | MISSING = MISSING
    app: Label | None = None
    component: Label | None = None
    traceId: str | None = Field(default=None, pattern=r"^[0-9a-f]{32}$")
    artifacts: list[Artifact] = Field(default_factory=list, max_length=16)

    @model_validator(mode="before")
    @classmethod
    def read_legacy_fields(cls, data):
        if isinstance(data, dict) and "ufb" in data:
            if "$schema" in data or data["ufb"] != VERSION:
                raise ValueError("Conflicting or unsupported manifest version")
            data = data.copy()
            del data["ufb"]
            data["$schema"] = MANIFEST_SCHEMA
        if isinstance(data, dict) and ("title" in data or "titleSource" in data):
            if "subject" in data or "subjectSource" in data:
                raise ValueError("Mixed subject fields")
            data = data.copy()
            for old, new in (("title", "subject"), ("titleSource", "subjectSource")):
                if old in data:
                    data[new] = data.pop(old)
        return data

    @model_validator(mode="after")
    def consistent(self):
        if (self.reportingApp is MISSING) != (self.reportingAppVersion is MISSING):
            raise ValueError("Include both reporting app and version or neither")
        if self.subjectSource and not self.subject:
            raise ValueError("A generated subject needs text")
        if not self.message and not self.artifacts:
            raise ValueError("Include a message or evidence")
        if len({a.id for a in self.artifacts}) != len(self.artifacts):
            raise ValueError("Duplicate artifact")
        if sum(a.size for a in self.artifacts) > LIMIT:
            raise ValueError("Bundle exceeds total limit")
        return self

    model_config = ConfigDict(
        serialize_by_alias=True,
        json_schema_extra={
            "dependentRequired": REPORTING_PAIR,
            "if": {"required": ["subjectSource"], "properties": {"subjectSource": {"const": "generated"}}},
            "then": {"required": ["subject"], "properties": {"subject": {"type": "string"}}},
            "anyOf": [
                {
                    "required": ["message"],
                    "properties": {"message": {"type": "string"}},
                },
                {
                    "required": ["artifacts"],
                    "properties": {"artifacts": {"minItems": 1}},
                },
            ]
        }
    )


class Receipt(Record):
    id: UUID
    received: str


class Note(Record):
    id: UUID
    message: Message


class Progress(Record):
    id: UUID
    offset: int
    complete: bool


class Submission(Receipt):
    manifest: Manifest
    transfers: list[Progress]
    notes: list[Note]


class Capabilities(Record):
    ufb: str = VERSION
    chunkBytes: int = CHUNK
    maxBytes: int = LIMIT
    features: list[str] = [
        "history",
        "offset-upload",
        "notes",
        "excision",
        "privacy-review",
    ]


class PrivacyCheck(Record):
    location: Literal["manifest", "attachment", "note"]
    index: int | None = None
    status: Literal["pending", "unchecked", "screened"]
    flags: list[str] = []
