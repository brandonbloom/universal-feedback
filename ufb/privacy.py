"""Category-only screening. Never copy matched values into a review."""

import re

from .model import Artifact, Manifest, PrivacyCheck

PATTERNS = {
    "private-key": r"-----BEGIN [A-Z ]{0,64}PRIVATE KEY-----",
    "authorization": r"\b(?:bearer|basic)\s+[\w.+/=-]{6,}",
    "credential": r"""\b(?:password|token|secret|api[_-]?key)\b[\s"']*[:=]\s*\S+""",
    "known-token": r"(?:gh[pousr]_|github_pat_|sk-)[a-z0-9_-]{10,}",
    "email": r"(?<![\w.+-])[\w.+-]+@[\w.-]+\.[a-z]{2,}",
}


def findings(text: str) -> list[str]:
    return sorted(
        name
        for name, pattern in PATTERNS.items()
        if re.search(pattern, text, re.IGNORECASE)
    )


def check_file(index: int, artifact: Artifact, data: bytes | None) -> PrivacyCheck:
    check = PrivacyCheck(location="attachment", index=index, status="pending")
    if data is None:
        return check
    check.status = "unchecked"
    media = artifact.mediaType
    if (
        media.startswith("text/")
        or media == "application/json"
        or media.endswith("+json")
    ):
        try:
            text = data.decode("utf-8")
        except UnicodeDecodeError:
            return check
        if "\0" not in text:
            check.status = "screened"
            check.flags = findings(text)
    return check


def machine_view(manifest: Manifest, parts=None) -> dict:
    checks = [
        PrivacyCheck(
            location="manifest",
            status="screened",
            flags=findings(manifest.model_dump_json()),
        )
    ]
    for index, artifact in enumerate(manifest.artifacts, 1):
        checks.append(
            check_file(index, artifact, parts.get(artifact.id) if parts else None)
        )
    return {
        "hasMessage": bool(manifest.message),
        "artifactCount": len(manifest.artifacts),
        "reviewFlags": sorted({flag for check in checks for flag in check.flags}),
        "checks": [check.model_dump() for check in checks],
    }
