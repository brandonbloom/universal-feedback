"""Check the draft schemas and examples with a small reader written from sink.md."""

import io
import json
import unicodedata
import warnings
from hashlib import sha256
from pathlib import Path, PurePosixPath
from zipfile import ZIP_DEFLATED, ZIP_STORED, ZipFile

import yaml
from jsonschema import Draft202012Validator

HERE = Path(__file__).parent
LIMIT = 32 << 20


def load(name):
    return json.loads((HERE / name).read_text())


FIELDS = Draft202012Validator(load("feedback.schema.json"))


class Text(yaml.BaseLoader):
    """YAML's failsafe schema, without anchors, aliases, tags or repeated keys."""

    def compose_node(self, parent, index):
        event = self.peek_event()
        if getattr(event, "anchor", None) or getattr(event, "tag", None):
            raise ValueError("anchor, alias or tag")
        return super().compose_node(parent, index)

    def construct_mapping(self, node, deep=False):
        keys = [key.value for key, _ in node.value]
        if len(keys) != len(set(map(str, keys))):
            raise ValueError("repeated key")
        return super().construct_mapping(node, deep)


def without_empty(value):
    if isinstance(value, dict):
        return {k: without_empty(v) for k, v in value.items() if v != ""}
    if isinstance(value, list):
        return [without_empty(v) for v in value]
    return value


def read_markdown(data):
    lines = data.decode("utf-8-sig").split("\n")
    if lines[0].removesuffix("\r") != "---":
        return {}, "\n".join(lines)
    end = next((i for i, x in enumerate(lines) if i and x.removesuffix("\r") == "---"), None)
    if end is None:
        raise ValueError("unclosed front matter")
    fields = yaml.load("\n".join(lines[1:end]), Loader=Text) or {}
    if not isinstance(fields, dict):
        raise ValueError("front matter is not a list of fields")
    fields = without_empty(fields)
    # Other details that don't match are shown as text, not refused.
    for error in FIELDS.iter_errors(fields):
        if error.absolute_path and error.absolute_path[0] in ("id", "files"):
            raise error
    return fields, "\n".join(lines[end + 1:])


def check_path(path):
    parts = path.split("/")
    if any(p in ("", ".", "..") for p in parts) or "\\" in path or any(ord(c) < 32 or ord(c) == 127 for c in path):
        raise ValueError("unsafe path")
    if any(len(p.encode()) > 255 for p in parts):
        raise ValueError("name is too long")
    if parts[0] in ("attachments", "data") and len(parts) != 2:
        raise ValueError("subfolder")


def read_zip(data):
    files, room = {}, LIMIT
    with ZipFile(io.BytesIO(data)) as archive:
        for entry in archive.infolist():
            name = entry.filename
            if not entry.flag_bits & 0x800:
                name = name.encode("cp437").decode("utf-8")  # Finder doesn't mark UTF-8 names.
            if name.endswith("/") or name.startswith("__MACOSX/") or name.split("/")[-1] == ".DS_Store":
                continue
            if entry.flag_bits & 1 or entry.compress_type not in (ZIP_STORED, ZIP_DEFLATED):
                raise ValueError("unsupported entry")
            if name in files:
                raise ValueError("repeated path")
            with archive.open(entry) as source:
                files[name] = source.read(room + 1)
            room -= len(files[name])
            if room < 0:
                raise ValueError("too large")
    tops = {name.split("/")[0] for name in files}
    if "feedback.md" not in files and len(tops) == 1:
        files = {name.partition("/")[2]: body for name, body in files.items()}
    if "feedback.md" not in files:
        raise ValueError("no feedback.md")
    return files


def read(data, bundle):
    """Return the fields and the paths still to come, or raise for an invalid report."""
    files = read_zip(data) if bundle else {"feedback.md": data}
    fields, message = read_markdown(files["feedback.md"])
    listed = fields.get("files", [])
    waiting = [f["path"] for f in listed if "later" in f]
    paths = [*files, *waiting]
    for path in paths:
        check_path(path)
    folded = {unicodedata.normalize("NFC", p).casefold() for p in paths}
    if len(folded) != len(paths) or len({f["path"] for f in listed}) != len(listed):
        raise ValueError("repeated path")
    if any(str(folder) in folded for p in folded for folder in PurePosixPath(p).parents):
        raise ValueError("file used as a folder")
    for item in listed:
        if "later" in item:
            continue
        body = files.get(item["path"])
        if body is None:
            raise ValueError("listed file is missing")
        if "size" in item and int(item["size"]) != len(body):
            raise ValueError("wrong size")
        if "sha256" in item and item["sha256"] != sha256(body).hexdigest():
            raise ValueError("wrong contents")
    if not message.strip() and not any(p.startswith(("attachments/", "data/")) for p in paths):
        raise ValueError("nothing to report")
    return fields, waiting


def encode(case):
    if "markdown" in case:
        return case["markdown"].encode()
    out = io.BytesIO()
    with warnings.catch_warnings(), ZipFile(out, "w", ZIP_DEFLATED if case.get("deflate") else ZIP_STORED) as archive:
        warnings.simplefilter("ignore")  # One example repeats a name on purpose.
        for name, body in case["entries"]:
            archive.writestr(name, body)
    return out.getvalue()


def main():
    for name in ("feedback.schema.json", "destination.schema.json", "report.schema.json"):
        Draft202012Validator.check_schema(load(name))
    spec = (HERE / "sink.md").read_text()
    description = spec.split("```json\n")[-1].split("```")[0]
    Draft202012Validator(load("destination.schema.json")).validate(json.loads(description))
    # The examples in the tracker spec, in order: answer, site description, report.
    answer, site, report = (json.loads(part.split("```")[0])
                            for part in (HERE / "tracker.md").read_text().split("```json\n")[1:])
    Draft202012Validator(load("report.schema.json")).validate(report)
    destination = json.loads(description) | site
    Draft202012Validator(load("destination.schema.json")).validate(destination)
    if not answer.keys() <= report.keys():
        raise ValueError("The answer to a report uses fields the report doesn't have")
    failed = 0
    cases = load("examples/cases.json")
    for case in cases:
        try:
            fields, waiting = read(encode(case), "entries" in case)
            result, reason = True, ""
            if fields != case.get("fields", fields) and not case.get("fields", {}).items() <= fields.items():
                result, reason = None, f"read {fields}"
            if waiting != case.get("waiting", []):
                result, reason = None, f"waiting for {waiting}"
        except Exception as error:
            result, reason = False, f"{type(error).__name__}: {str(error).splitlines()[0]}"
        if result is not case["accept"]:
            failed += 1
            print(f"FAIL {case['name']}: {reason or 'accepted'}")
        elif not case["accept"]:
            print(f"ok   {case['name']} (rejected: {reason})")
    print(f"{len(cases) - failed} of {len(cases)} examples behave as the spec says")
    return bool(failed)


if __name__ == "__main__":
    raise SystemExit(main())
