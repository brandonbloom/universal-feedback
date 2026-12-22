"""Build a static site. Only explicitly listed assets are copied."""

import gzip
import json
import os
import re
import shutil
import subprocess
from html import escape
from html.parser import HTMLParser
from pathlib import Path

import markdown
from pagefind_bin import get_executable

from api_reference import api_reference, json_example
from site_sections import destinations, groups, sections, spec
from ufb.model import DESTINATION_SCHEMA, SDK, VERSION


def embed_sizes():
    """Measure the native modules as served, compressing each response separately."""
    modules = {path.name: (out / path).read_bytes() for path in Path("web").glob("*.js")}
    # The SDK uses relative ES imports. Follow static edges only, including re-exports.
    imports = re.compile(r"""^\s*(?:import\s+|export\s+(?=[{*]))(?:[^;]*?\bfrom\s+)?["']\./([^"']+)["']""", re.M)

    def graph(entry):
        pending, seen = {entry}, set()
        while pending:
            name = pending.pop()
            seen.add(name)
            pending.update(set(imports.findall(modules[name].decode())) - seen)
        return seen

    idle = graph("embed.js")
    opened = idle | graph("composer.js")
    rows = [
        ("Page load", idle),
        ("First open", opened - idle),
        ("Extension check", graph("bridge.js") - opened),
        ("Screenshot or recording", graph("collect.js") - opened),
        ("Preview scrub", graph("privacy.js") - opened),
        ("Annotate page", graph("visual-feedback.js") - opened),
        ("Annotate media", graph("media-editor.js") - opened),
        ("Cover details", graph("mask-editor.js") - opened),
        ("Ask for details", graph("form.js") - opened),
        ("Design suggestions", graph("design-feedback.js") - opened - graph("visual-feedback.js")),
        ("Prepare annotations", graph("annotations.js") - opened),
        ("Save bundle", graph("archive.js") - opened),
    ]
    table = ["| When | Files | Raw | Gzip |", "| --- | ---: | ---: | ---: |"]
    for label, files in rows:
        if not files:
            continue
        raw = sum(len(modules[name]) for name in files)
        zipped = sum(len(gzip.compress(modules[name], compresslevel=9, mtime=0)) for name in files)
        table.append(f"| {label} | {len(files)} | {raw:,} B | {zipped:,} B |")
    return "\n".join(table)


EDITION = json.loads(Path("spec/openapi.json").read_text())["info"]["version"]
static = os.getenv("UFB_STATIC_SITE") == "1"
body_tag = "<body data-static>" if static else "<body>"
out = Path("dist")
out.mkdir(exist_ok=True)
# Publish only reviewed synthetic fixtures. Avoid copying test output or user drafts.
screens = {
    "mac-draft": "apps/macos/Snapshots/Feedback/Previews/Draft/mac.{scheme}.png",
    "mac-sent": "apps/macos/Snapshots/Feedback/Previews/Sent feedback/mac.{scheme}.png",
    "ios-draft": "apps/ios/Snapshots/Feedback/Previews/Draft/iphone.{scheme}.png",
    "ios-sent": "apps/ios/Snapshots/Feedback/Previews/Sent feedback/iphone.{scheme}.png",
    "studio": "storybook/Snapshots/studio{suffix}.png",
    "composer": "storybook/Snapshots/composer{suffix}.png",
    "popup": "storybook/Snapshots/popup{suffix}.png",
    "capture": "storybook/Snapshots/capture{suffix}.png",
}
(out / "screens").mkdir(exist_ok=True)
for name, source in screens.items():
    for scheme, suffix in (("light", ""), ("dark", "-dark")):
        data = Path(source.format(scheme=scheme, suffix=suffix)).read_bytes()
        if not data.startswith(b"\x89PNG\r\n\x1a\n"):
            raise ValueError(f"Missing {scheme} snapshot for {name}. Run git lfs pull before building docs.")
        (out / "screens" / f"{name}{suffix}.png").write_bytes(data)


def picture(match):
    name = match[1]
    if name not in screens:
        raise ValueError(f"Unknown screen {name}")
    return (f'<picture><source media="(prefers-color-scheme: dark)" '
            f'srcset="screens/{name}-dark.png">{match[0]}</picture>')


description = out / ".well-known/ufb.json"
discovery_link = '<link rel="ufb" type="application/json" href="{}.well-known/ufb.json">' if static else ""
if static:
    # GitHub Pages serves this project under /universal-feedback/. Keep this
    # temporary destination independent of the origin-wide Go receiver route.
    description.parent.mkdir(exist_ok=True)
    description.write_text(json.dumps({
        "$schema": DESTINATION_SCHEMA,
        "organization": "Universal Feedback Bus",
        "name": "Local docs feedback",
        "delivery": [{
            "method": "resumable",
            "url": "http://127.0.0.1:57704/ufb",
            "auth": "none",
            "accepts": ["text", "files"],
        }],
    }, indent=2) + "\n")
else:
    description.unlink(missing_ok=True)
(out / "app").mkdir(exist_ok=True)
for asset in ("index.html", "studio.css", "studio.js", "bundle.js"):
    shutil.copy(Path("apps/web") / asset, out / "app" / asset)
if static:
    app = out / "app/index.html"
    app.write_text(app.read_text().replace("<body>", discovery_link.format("../") + body_tag))
little_list = Path("web/examples/little-list")
for folder, pattern in [("spec", "**/*.json"), ("web", "*.js"), ("web/vendor", "*.js"), (little_list, "demo.js")]:
    for asset in Path(folder).glob(pattern):
        if asset.is_symlink():
            raise ValueError(f"Refusing to publish symlink {asset}")
        (out / asset).parent.mkdir(exist_ok=True, parents=True)
        shutil.copy(asset, out / asset)
(out / "brand").mkdir(exist_ok=True)
for name in ("icon", "ufb", "gus"):
    artwork = Path(f"site/brand/{name}.svg").read_text()
    (out / f"brand/{name}.svg").write_text(artwork)
    (out / f"brand/{name}-paper.svg").write_text(artwork.replace("#162335", "#F3F1EB"))

for src in [
    "site/style.css",
    "site/search.js",
    "site/screens.js",
    "site/feedback.js",
    "examples/note.json",
    "examples/video.json",
]:
    shutil.copy(src, out)
subprocess.run(
    ["dot", "-Tsvg", "docs/model.dot", "-o", str(out / "model.svg")], check=True
)
diagram = out / "model.svg"
diagram.write_text(diagram.read_text().replace("</svg>", """<style>
@media (prefers-color-scheme: dark) {
  .node path { fill: #2e4056 }
  text { fill: #f3f1eb }
  .edge path, .edge polygon { stroke: #b8d7ea }
  .edge polygon { fill: #b8d7ea }
}
</style></svg>"""))
catalog = json.loads(Path("registry.json").read_text())
for entry in catalog:
    assert Path(entry["entry"]).exists()
    entry.update(version=SDK, stability="alpha", spec=VERSION)
(out / "registry.json").write_text(json.dumps(catalog, indent=2))
(out / "filter.js").write_text("""
const input = document.querySelector('#filter');
input.addEventListener('input',()=>{
  let count=0;
  for(const card of document.querySelectorAll('article')){
    card.hidden=!card.textContent.toLowerCase().includes(input.value.toLowerCase());
    if(!card.hidden) count++;
  }
  document.querySelector('#results').textContent=count+' components';
});
""")


def cards():
    content = f'<input type="search" id="filter" placeholder="Search Swift, receiver, JavaScript…" aria-label="Search components"><small id="results" aria-live="polite">{len(catalog)} components</small>'
    for row in catalog:
        e = {k: escape(v) for k, v in row.items()}
        content += """<article><small>{kind} · {stack}</small><h3><a href="{guide}.html">{name} →</a></h3>
        <p>{use}</p><p>Data · {data}</p><code>{entry}</code></article>""".format(**e)
    return content + '<script src="filter.js"></script>'


def profile_reference():
    catalog = json.loads(Path("spec/profiles.json").read_text())
    assert catalog["ufb"] == VERSION
    rows = []
    for entry in catalog["profiles"]:
        name = escape(entry["title"])
        profile = escape(entry["id"])
        media = escape(entry["mediaType"])
        rows.append(
            f"<h3>{name}</h3><p><code>{profile}</code> · <code>{media}</code></p>"
        )
        rows.append(f"<p>{escape(entry['format'])} {escape(entry['privacy'])}</p>")
        if "schema" in entry:
            schema = escape(entry["schema"])
            example = json_example(entry["example"])
            rows.append(
                f'<a href="spec/{schema}">JSON Schema →</a>{example}'
            )
    return "".join(rows)


def spec_source(slug):
    """Read a spec page, pointing its links at the built pages and schemas."""
    text = Path(f"spec/{slug}.md").read_text()
    text = re.sub(r"\]\(([a-z]+)\.md", r"](\1.html", text)
    return re.sub(r"\]\(([a-z.]+\.json)\)", r"](spec/\1)", text)


search_button = Path("site/search.html").read_text()
search_dialog = Path("site/search-dialog.html").read_text()
feedback_template = Path("site/feedback.html").read_text()


def feedback(page):
    return feedback_template.format(
        page=escape(page),
        version=SDK,
        bridge=" data-bridge" if Path("web/bridge.js").is_file() else "",
    )


for slug, title in dict(index="Overview", demo="Little List", **sections).items():

    def links(items, slug=slug):
        return "".join(
            '<a href="'
            + k
            + '.html"'
            + (' aria-current="page"' if k == slug else "")
            + ">"
            + escape(v)
            + "</a>"
            for k, v in items.items()
        )

    directory = "".join(
        f'<div class="topic"><strong>{escape(label)}</strong>{links(pages)}</div>'
        for label, pages in groups.items()
    )
    docs_state = (
        ' aria-current="true"' if slug in sections and slug not in destinations else ""
    )
    if slug in sections:
        content = spec_source(slug) if slug in spec else Path(f"docs/{slug}.md").read_text()
        if slug == "web":
            content = content.replace("<!-- embed-sizes -->", embed_sizes())
        body = markdown.markdown(
            content, extensions=["tables", "fenced_code", "codehilite"],
            extension_configs={"codehilite": {"guess_lang": False}},
        )
        body = re.sub(r'<img class="screen" src="screens/([a-z-]+)\.png"[^>]*>', picture, body)
        references = {
            "android": [("Dokka", "android/index.html")],
            "python": [("Python API", "python.html")],
            "web": [("JSDoc", "web/index.html")],
            "swift": [("DocC", "swift/documentation/ufb/index.html")],
            "go": [("Go documentation", "go.html"), ("Sink API", "sink.html"), ("Older receiver API", "receiver.html")],
        }
        for label, target in references.get(slug, []):
            if (out / "api" / target).is_file():
                target = target.removesuffix("index.html")
                body = body.replace(
                    "</h1>", f'</h1><p><a href="api/{target}">{label} →</a></p>', 1
                )
        if slug == "profiles":
            body += profile_reference()
        if slug == "delivery":
            body += api_reference()
        content = f'<div class="docs"><aside><div class="sidebar" role="navigation" aria-label="Documentation">{directory}</div></aside><div class="copy"><small>{f"Unstable · {EDITION if slug in spec else VERSION}"}</small>{body}{cards() if slug == "registry" else ""}</div></div>'
    elif slug == "demo":
        content = (little_list / "demo.html").read_text()
    else:
        content = Path(f"site/{slug}.html").read_text()
    viewer = '<script type="module" src="screens.js"></script>' if '<img class="screen"' in content else ""
    (out / f"{slug}.html").write_text(f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title} · Universal Feedback Bus</title><link rel="stylesheet" href="style.css">{discovery_link.format("")}
<link rel="icon" href="brand/icon.svg" type="image/svg+xml">
<link rel="icon" href="brand/icon-paper.svg" type="image/svg+xml" media="(prefers-color-scheme: dark)"></head>
{body_tag}<header><nav class="wrap"><a class="brand" href="index.html">
<picture>
  <source media="screen and (max-width: 480px) and (prefers-color-scheme: dark)" srcset="brand/icon-paper.svg">
  <source media="screen and (max-width: 480px)" srcset="brand/icon.svg">
  <source media="screen and (prefers-color-scheme: dark)" srcset="brand/ufb-paper.svg">
  <img src="brand/ufb.svg" alt="UFB home">
</picture></a>
<div class="links">
{search_button}
<button class="docs-toggle" popovertarget="docs-menu"{docs_state}>Docs</button>
<div id="docs-menu" popover><div class="topics">{directory}</div></div>
{links(dict(destinations, review="Review"))}
<a class="button secondary" href="demo.html">Demo<span class="demo-arrow"> →</span></a>
{feedback(title)}</div></nav></header>
<main class="wrap">{content}</main>
{search_dialog}{viewer}
<footer><div class="wrap between"><span>Universal Feedback Bus · Unstable draft {EDITION}</span>
<a href="spec/openapi.json">OpenAPI 3.1 →</a><a href="spec/feedback.schema.json">JSON Schema →</a></div></footer></body></html>""")

# Index only the documentation we rendered, excluding navigation, apps, the
# duplicate handbook and any unrelated HTML left in a development build.
subprocess.run([
    get_executable(), "--site", str(out), "--root-selector", ".copy",
    "--glob", "{" + ",".join(sections) + "}.html", "--quiet",
], check=True)


entry = json.loads((out / "pagefind/pagefind-entry.json").read_text())
if entry["languages"]["en"]["page_count"] != len(sections):
    raise ValueError("Search index must include every documentation page exactly once")


class SearchText(HTMLParser):
    def __init__(self):
        super().__init__()
        self.words = []

    def handle_data(self, data):
        self.words.extend(data.split())


# The local receivers forbid WebAssembly. Keep their policy intact while
# providing a small, same-origin text index for the same set of guides.
local_index = out / "search-local.json"
if static:
    local_index.unlink(missing_ok=True)
else:
    fallback = []
    for slug, title in sections.items():
        parser = SearchText()
        parser.feed((out / f"{slug}.html").read_text().split('<div class="copy">', 1)[1].split("</main>", 1)[0])
        fallback.append([slug + ".html", title, " ".join(parser.words)])
    local_index.write_text(json.dumps(fallback))
