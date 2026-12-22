"""Write and read reports on this computer, as spec/sink.md describes."""

import io
import json
import re
import unicodedata
import zlib
from dataclasses import dataclass, field
from hashlib import sha256
from pathlib import Path
from uuid import uuid4
from zipfile import ZIP_DEFLATED, ZIP_STORED, BadZipFile, ZipFile, ZipInfo

import yaml

EDITION = "2026.12.22"
MARKDOWN = "feedback.md"
LIMIT = 128 << 20
PICTURES = (".png", ".jpg", ".jpeg", ".gif", ".webp", ".heic", ".avif", ".svg")
ORDER = ["ufb", "id", "time", "subject", "app", "version", "url", "reply", "platform", "os", "browser", "device", "via"]


class InvalidReport(ValueError):
    """The report breaks the spec."""


class ReportTooLarge(ValueError):
    """The report is larger than its reader accepts."""


@dataclass
class Report:
    """A report. Files are bytes by path. Everything from elsewhere is untrusted."""

    message: str = ""
    fields: dict = field(default_factory=dict)
    files: dict[str, bytes] = field(default_factory=dict)
    # Paths of files that will follow. Reading a report fills it in.
    later: list[str] = field(default_factory=list)
    # The exact feedback.md that was read, so that sending it again is a repeat.
    markdown: str | None = None

    @classmethod
    def new(cls, message="", **fields):
        """Start a report with a new ID, so that sending it can be retried."""
        return cls(message, {"ufb": EDITION, "id": str(uuid4()), **fields})

    def attach(self, name, data):
        """Add a file the reporter chose. Return its path, which they should see."""
        name = _safe_name(name)
        stem, dot, extension = name.rpartition(".")
        extension = dot + extension if stem else ""
        taken = {_fold(path) for path in self.files}
        n = 2
        path = "attachments/" + name
        while _fold(path) in taken:
            end = f" ({n}){extension}"
            path = "attachments/" + _shorten(name.removesuffix(extension), 255 - len(end.encode())) + end
            n += 1
        self._add(path, data)
        return path

    def add_data(self, name, data):
        """Add a file that answers a named request, such as system.json."""
        path = "data/" + name
        if name != _safe_name(name) or _fold(path) in {_fold(p) for p in self.files}:
            raise ValueError(f"{name!r} can't be used as a data file name")
        self._add(path, data)
        return path

    def _add(self, path, data):
        self.files[path] = bytes(data)
        self.markdown = None

    def dumps(self):
        """Return feedback.md as text."""
        if self.markdown is not None and _parse(self.markdown) == (_plain(self.fields), self.message):
            return self.markdown
        return _front_matter(_plain(self.fields)) + self.message

    def pack(self):
        """Return the report as .ufb bytes, after checking it."""
        text = self.dumps()
        _check(text, self.files)
        out = io.BytesIO()
        with ZipFile(out, "w", ZIP_STORED) as archive:
            for path, data in [(MARKDOWN, text.encode()), *sorted(self.files.items())]:
                archive.writestr(ZipInfo(path), data)
        return out.getvalue()

    def save(self, path):
        """Write a new .ufb file. An existing file is never replaced."""
        data = self.pack()
        with open(path, "xb") as out:
            out.write(data)

    def without_files(self):
        """Return the same report with every file marked to follow it."""
        known = {entry["path"]: entry for entry in _plain(self.fields).get("files", [])}
        entries = [entry for path, entry in known.items() if path not in self.files]
        for path, data in sorted(self.files.items()):
            entries.append(known.get(path, {}) | {
                "path": path, "size": str(len(data)), "sha256": sha256(data).hexdigest(), "later": "true",
            })
        text = _front_matter(_plain(self.fields) | {"files": entries}) + self.message
        return _check(text, {})


def place(path, label=None):
    """Return the line that shows a file there. Put an empty line before and after it."""
    label = re.sub(r"([\\\[\]])", r"\\\1", re.sub(r"[\r\n]+", " ", label or path.split("/")[-1]))
    target = path.replace("%", "%25").replace("#", "%23").replace("&", "%26")
    return f"{'!' if path.lower().endswith(PICTURES) else ''}[{label}](<{target}>)"


def read(source, limit=LIMIT):
    """Read a report from a path or from bytes: a .ufb file or a single Markdown file."""
    if not isinstance(source, bytes):
        with Path(source).open("rb") as file:
            source = file.read(limit + 1)
    if len(source) > limit:
        raise ReportTooLarge("the report is too large")
    if source[:2] == b"PK":
        files = _unzip(source, limit)
    else:
        files = {MARKDOWN: source}
    try:
        text = files.pop(MARKDOWN).decode()
    except KeyError:
        raise InvalidReport(f"{MARKDOWN} is missing") from None
    except UnicodeDecodeError:
        raise InvalidReport(f"{MARKDOWN} isn't UTF-8 text") from None
    return _check(text, files)


def _safe_name(name):
    name = name.encode("utf-8", "replace").decode()
    name = re.sub(r'[\x00-\x1f\x7f-\x9f/\\<>:"|?*]', "-", name).lstrip(".").rstrip(". ") or "file"
    if re.match(r"(con|prn|aux|nul|(com|lpt)[0-9¹²³])(\.|$)", name, re.I):
        name = "_" + name
    if len(name.encode()) > 255:
        stem, dot, extension = name.rpartition(".")
        extension = dot + extension if stem and len(extension.encode()) < 31 else ""
        name = _shorten(name.removesuffix(extension), 255 - len(extension.encode())) + extension
    return name.rstrip(". ")


def _shorten(text, size):
    return text.encode()[:size].decode(errors="ignore")


def _fold(path):
    return unicodedata.normalize("NFC", path).casefold()


def _plain(value):
    """Return what a reader would get back: text, lists and maps, without empty fields."""
    if isinstance(value, dict):
        return {str(k): _plain(v) for k, v in value.items() if v is not None and v != ""}
    if isinstance(value, (list, tuple)):
        return [_plain("" if v is None else v) for v in value]
    return str(value)


def _quote(text):
    return re.sub(
        r"[\x7f-\x9f\u2028\u2029\ufeff\ufffe\uffff]", lambda c: f"\\u{ord(c[0]):04x}",
        json.dumps(text, ensure_ascii=False),
    )


def _key(name):
    return name if re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]*", name) else _quote(name)


def _inline(value):
    if isinstance(value, dict):
        return "{" + ", ".join(f"{_quote(k)}: {_inline(v)}" for k, v in sorted(value.items())) + "}"
    if isinstance(value, list):
        return "[" + ", ".join(map(_inline, value)) + "]"
    return _quote(value)


def _front_matter(fields):
    def rank(name):
        return (len(ORDER) + (name == "files") if name not in ORDER else ORDER.index(name), name)

    lines = ["---"]
    for name in sorted(fields, key=rank):
        value = fields[name]
        if not isinstance(value, list) or not any(isinstance(item, dict) and item for item in value):
            lines.append(f"{_key(name)}: {_inline(value)}")
            continue
        lines.append(_key(name) + ":")
        for item in value:
            if not isinstance(item, dict) or not item:
                lines.append("  - " + _inline(item))
                continue
            for i, key in enumerate(sorted(item, key=lambda k: (k != "path", k))):
                lines.append(("    " if i else "  - ") + f"{_key(key)}: {_inline(item[key])}")
    return "\n".join([*lines, "---", ""])


class _Text(yaml.BaseLoader):
    """YAML's failsafe schema, without anchors, aliases, tags or repeated keys."""

    def compose_node(self, parent, index):
        event = self.peek_event()
        if getattr(event, "anchor", None) or getattr(event, "tag", None):
            raise InvalidReport("the details use a YAML anchor, alias or tag")
        return super().compose_node(parent, index)

    def construct_mapping(self, node, deep=False):
        keys = [key.value for key, _ in node.value]
        if any(not isinstance(key, str) for key in keys) or len(keys) != len(set(keys)):
            raise InvalidReport("the details repeat a field or use an unsupported name")
        return super().construct_mapping(node, deep)


def _parse(text):
    text = text.removeprefix("\ufeff")
    if not re.match(r"---\r?(\n|\Z)", text):
        return {}, text
    start = text.find("\n")
    end = start > 0 and re.compile(r"\n---\r?(\n|\Z)").search(text, start)
    if not end:
        raise InvalidReport("the details have no closing ---")
    try:
        fields = yaml.load(text[start + 1:end.start() + 1], Loader=_Text) or {}
    except (yaml.YAMLError, RecursionError):
        raise InvalidReport("the details aren't valid YAML") from None
    if not isinstance(fields, dict):
        raise InvalidReport("the details aren't a list of fields")
    return _plain(fields), text[end.end():]


FILE_RULES = {
    "path": r".+",
    "type": r"[^\s/]+/[^\s/]+",
    "profile": r"[^\r\n]*\S[^\r\n]*",
    "size": r"0|[1-9][0-9]*",
    "sha256": r"[0-9a-f]{64}",
    "later": r"true",
}


def _check(text, files):
    """Apply the rules for a whole report, shared by writing and reading."""
    fields, message = _parse(text)
    if "id" in fields and not (isinstance(fields["id"], str)
                               and re.fullmatch(r"[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}", fields["id"])):
        raise InvalidReport("the id must be a lowercase UUID")
    listed = fields.get("files", [])
    if not isinstance(listed, list) or any(not isinstance(entry, dict) or "path" not in entry for entry in listed):
        raise InvalidReport("files must be a list of files with paths")
    for entry in listed:
        for name, rule in FILE_RULES.items():
            if name in entry and not (isinstance(entry[name], str) and re.fullmatch(rule, entry[name], re.S)):
                raise InvalidReport(f"files has an unusable {name}")
        path = entry["path"]
        if "later" in entry and not {"size", "sha256"} <= entry.keys():
            raise InvalidReport(f"{path!r} needs a size and sha256 to arrive later")
        if path not in files:
            if "later" not in entry and path != MARKDOWN:
                raise InvalidReport(f"{path!r} is listed but isn't in the report")
        elif entry.get("size", str(len(files[path]))) != str(len(files[path])):
            raise InvalidReport(f"{path!r} has the wrong size")
        elif "sha256" in entry and entry["sha256"] != sha256(files[path]).hexdigest():
            raise InvalidReport(f"{path!r} has the wrong contents")
    if len({entry["path"] for entry in listed}) != len(listed):
        raise InvalidReport("a file is listed twice")
    later = [entry["path"] for entry in listed if entry["path"] not in files and entry["path"] != MARKDOWN]
    _check_paths([MARKDOWN, *files, *later])
    if not message.strip() and not any(path.startswith(("attachments/", "data/")) for path in [*files, *later]):
        raise InvalidReport("add a message or a file")
    return Report(message, fields, files, later, text)


def _check_paths(paths):
    seen = set()
    for path in paths:
        parts = path.split("/")
        if re.search(r"[\x00-\x1f\x7f\\]", path) or any(
            part in ("", ".", "..") or len(part.encode("utf-8", "replace")) > 255 for part in parts
        ):
            raise InvalidReport(f"{path!r} isn't a safe path")
        if parts[0] in ("attachments", "data") and len(parts) != 2:
            raise InvalidReport(f"{path!r} must be directly inside its folder")
        if _fold(path) in seen:
            raise InvalidReport(f"{path!r} matches another name")
        seen.add(_fold(path))
    for path in seen:
        while "/" in path:
            path = path.rpartition("/")[0]
            if path in seen:
                raise InvalidReport("a file's path is also a folder")


def _unzip(data, limit):
    files, room = {}, limit
    try:
        with ZipFile(io.BytesIO(data)) as archive:
            if len(archive.infolist()) > 10_000:
                raise ReportTooLarge("the report has too many files")
            for entry in archive.infolist():
                # orig_filename keeps characters that zipfile would clean up.
                name = entry.orig_filename
                if not entry.flag_bits & 0x800:
                    name = name.encode("cp437").decode()  # Finder doesn't mark UTF-8 names.
                if name.endswith("/") or name.startswith("__MACOSX/") or name.split("/")[-1] == ".DS_Store":
                    continue
                if entry.flag_bits & 1 or entry.compress_type not in (ZIP_STORED, ZIP_DEFLATED):
                    raise InvalidReport(f"{name!r} is encrypted or uses an unsupported compression method")
                if name in files:
                    raise InvalidReport(f"{name!r} appears twice")
                with archive.open(entry) as source:
                    files[name] = source.read(room + 1)
                room -= len(files[name])
                if room < 0:
                    raise ReportTooLarge("the report is too large")
    except (InvalidReport, ReportTooLarge):
        raise
    except (BadZipFile, ValueError, EOFError, NotImplementedError, OSError, zlib.error):
        raise InvalidReport("this isn't a readable ZIP file") from None
    if MARKDOWN not in files and len({name.split("/")[0] for name in files}) == 1:
        files = {name.partition("/")[2]: body for name, body in files.items()}
    return files
