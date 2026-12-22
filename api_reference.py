"""Render the local receiver contract for the website and offline handbook."""

import json
from html import escape
from pathlib import Path

from markdown.extensions.codehilite import CodeHilite

from ufb.model import VERSION


def json_example(data):
    return CodeHilite(json.dumps(data, indent=2, ensure_ascii=False), lang="json").hilite()


def schema_type(schema):
    if "anyOf" in schema:
        return " or ".join(schema_type(item) for item in schema["anyOf"])
    if "$ref" in schema:
        name = escape(schema["$ref"].split("/")[-1])
        return f'<a href="#schema-{name}">{name}</a>'
    if schema.get("type") == "array":
        return "array of " + schema_type(schema["items"])
    return escape(schema.get("type", "unspecified"))


def formats(item):
    return ", ".join(
        f"{escape(media)} · {schema_type(value.get('schema', {}))}"
        for media, value in item.get("content", {}).items()
    )


def api_reference():
    spec = json.loads(Path("spec", VERSION, "openapi.json").read_text())
    rows = []
    for path, methods in spec["paths"].items():
        for method, op in methods.items():
            label = escape(f"{method.upper()} {path}")
            rows.append(
                f"<details><summary><code>{label}</code> · {escape(op['summary'])}</summary>"
            )
            if "description" in op:
                rows.append(f"<p>{escape(op['description'])}</p>")
            for param in op.get("parameters", []):
                required = "required" if param.get("required") else "optional"
                schema = param["schema"]
                limits = "".join(
                    f", {key} {escape(str(schema[key]))}"
                    for key in ("minimum", "maximum", "default", "format")
                    if key in schema
                )
                rows.append(
                    f"<p>{escape(param['in'].title())} · <code>{escape(param['name'])}</code> · {schema_type(schema)}, {required}{limits}</p>"
                )
            if "requestBody" in op:
                rows.append(f"<p>Body · {formats(op['requestBody'])}</p>")
            rows.append("<ul>")
            for status, response in op["responses"].items():
                detail = formats(response) or escape(response["description"])
                rows.append(f"<li><strong>{escape(status)}</strong> · {detail}</li>")
            rows.append("</ul></details>")
    rows.append("<h3>Data models</h3>")
    for name, schema in spec["components"]["schemas"].items():
        label = escape(name)
        rows.append(f'<section id="schema-{label}"><h4>{label}</h4>')
        rows.append(
            "<table><thead><tr><th>Field</th><th>Type</th><th>Constraints</th></tr></thead><tbody>"
        )
        for key, field in schema.get("properties", {}).items():
            required = "required" if key in schema.get("required", []) else "optional"
            constraints = [required]
            for option in [field, *field.get("anyOf", [])]:
                for prop in (
                    "format",
                    "const",
                    "default",
                    "minimum",
                    "exclusiveMinimum",
                    "maximum",
                    "minLength",
                    "maxLength",
                    "maxItems",
                    "pattern",
                ):
                    if prop in option:
                        value = escape(json.dumps(option[prop], ensure_ascii=False))
                        constraints.append(f"{prop} <code>{value}</code>")
            rows.append(
                f"<tr><td><code>{escape(key)}</code></td><td>{schema_type(field)}</td><td>{', '.join(constraints)}</td></tr>"
            )
        rows.append("</tbody></table>")
        body = json_example(schema)
        rows.append(
            f"<details><summary>JSON Schema</summary>{body}</details></section>"
        )
    return "".join(rows)
