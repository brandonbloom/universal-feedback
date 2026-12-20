"""Conservative machine view. No user text, identifiers, filenames or file bytes escape."""

import re

from .model import Manifest

PATTERNS = {
    "private-key": r"-----BEGIN [A-Z ]*PRIVATE KEY-----",
    "authorization": r"\b(?:bearer|basic)\s+[\w.+/=-]{6,}",
    "credential": r"\b(?:password|token|secret|api[_-]?key)\b[\s\"']*[:=]\s*\S+",
    "known-token": r"(?:gh[pousr]_|github_pat_|sk-)[a-z0-9_-]{10,}",
    "email": r"[\w.+-]+@[\w.-]+\.[a-z]{2,}",
}


def findings(manifest: Manifest) -> list[str]:
    text = manifest.model_dump_json()
    return sorted(
        name
        for name, pattern in PATTERNS.items()
        if re.search(pattern, text, re.IGNORECASE)
    )


def machine_view(manifest: Manifest) -> dict:
    return {
        "hasMessage": bool(manifest.message),
        "artifactCount": len(manifest.artifacts),
        "reviewFlags": findings(manifest),
    }
