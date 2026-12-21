"""Advisory Send checks for drafts, independent of delivery and privacy review."""

import json
import re
from dataclasses import dataclass
from ipaddress import ip_address
from string import ascii_lowercase, ascii_uppercase
from typing import Literal

import httpx

from .model import DESTINATION_SCHEMA
from .routes import ROUTES

_LIMIT = 32 * 1024
_FOLD = str.maketrans(ascii_uppercase, ascii_lowercase)
_REQUIRED = {"id", "ifMissing", "message"}


@dataclass(frozen=True)
class Finding:
    """A missing item and the untrusted plain-text reminder to display."""

    source: Literal["local", "destination"]
    id: str
    if_missing: str
    message: str


def _line(value, limit):
    return (
        isinstance(value, str)
        and len(value) <= limit
        and bool(value.strip())
        and not re.search(r"[\x00-\x1f\x7f\x85\u2028\u2029\ud800-\udfff]", value)
    )


def _rules(entries):
    if not isinstance(entries, list) or len(entries) > 16:
        return []
    valid = {}
    for rule in entries:
        if (
            isinstance(rule, dict)
            and _REQUIRED <= rule.keys() <= _REQUIRED | {"whenContains"}
            and isinstance(rule["id"], str)
            and re.fullmatch("[a-z][a-z0-9-]{0,47}", rule["id"])
            and rule["ifMissing"] in ("message", "file", "image", "video")
            and _line(rule["message"], 200)
            and ("whenContains" not in rule or _line(rule["whenContains"], 64))
        ):
            valid.setdefault(rule["id"], rule)
    return list(valid.values())


def check_send(message: str | None, media_types=(), *, local=None, discovered=None) -> list[Finding]:
    """Evaluate two lists of rule dictionaries offline, local reminders first."""
    text = (message or "").translate(_FOLD)
    types = tuple(media_types)
    present = {
        "message": bool(text.strip()),
        "file": bool(types),
        "image": any(t.lower().startswith("image/") for t in types),
        "video": any(t.lower().startswith("video/") for t in types),
    }
    return [
        Finding(source, rule["id"], rule["ifMissing"], rule["message"])
        for source, entries in (("local", local), ("destination", discovered))
        for rule in _rules(entries)
        if not present[rule["ifMissing"]]
        and rule.get("whenContains", "").translate(_FOLD) in text
    ]


def parse_send_checks(data: bytes) -> list[dict]:
    """Extract optional reminders from a UTF-8 destination descriptor."""
    if len(data) > _LIMIT:
        return []
    try:
        descriptor = json.loads(data.decode("utf-8"))
    except (ValueError, RecursionError):
        return []
    if not isinstance(descriptor, dict) or descriptor.get("$schema") != DESTINATION_SCHEMA:
        return []
    return _rules(descriptor.get("sendChecks"))


def _loopback(host):
    try:
        return ip_address(host).is_loopback
    except ValueError:
        return host == "localhost"


def discover_send_checks(origin: str, *, transport=None) -> list[dict]:
    """Explicitly look up reminders without using the delivery client's credentials."""
    if "\\" in origin or re.search(r"[\x00-\x20\x7f]", origin):
        raise ValueError("Invalid destination")
    if not re.match(r"^[a-zA-Z][a-zA-Z0-9+.-]*://", origin):
        origin = "https://" + origin
    url = httpx.URL(origin)
    if not url.host or url.userinfo or not (
        url.scheme == "https" or (url.scheme == "http" and _loopback(url.host))
    ):
        raise ValueError("Expected HTTPS or loopback HTTP without credentials")
    target = url.copy_with(path=ROUTES["discover"], query=None, fragment=None)
    headers = {"Accept": "application/json", "Accept-Encoding": "identity"}
    with httpx.Client(transport=transport, trust_env=False, follow_redirects=False) as client:
        with client.stream("GET", target, headers=headers) as response:
            response.raise_for_status()
            encoding = response.headers.get("content-encoding", "identity")
            if response.status_code != 200 or encoding.lower() != "identity":
                return []
            # Mock transports may return a response with an already buffered body.
            if response.is_stream_consumed:
                return parse_send_checks(response.content)
            data = bytearray()
            for chunk in response.iter_raw():
                if len(data) + len(chunk) > _LIMIT:
                    return []
                data.extend(chunk)
            return parse_send_checks(data)
