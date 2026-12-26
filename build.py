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

from site_sections import groups, sections, spec
from ufb import __version__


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
        ("Send", graph("sink.js") - opened),
        ("Send by email", graph("mail.js") - opened),
        ("Open a GitHub issue", graph("issue.js") - opened),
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
REPOSITORY = "https://github.com/brandonbloom/universal-feedback"
static = os.getenv("UFB_STATIC_SITE") == "1"
body_tag = "<body data-static>" if static else "<body>"
out = Path("dist")
out.mkdir(exist_ok=True)
# Publish only reviewed synthetic fixtures. Avoid copying test output or user drafts.
screens = {
    "mac-quick": "apps/macos/Snapshots/Feedback/Previews/Quick Feedback/mac.{scheme}.png",
    "mac-draft": "apps/macos/Snapshots/Feedback/Previews/Draft/mac.{scheme}.png",
    "mac-email": "apps/macos/Snapshots/Feedback/Previews/Email/mac.{scheme}.png",
    "mac-sent": "apps/macos/Snapshots/Feedback/Previews/Sent feedback/mac.{scheme}.png",
    "ios-draft": "apps/ios/Snapshots/Feedback/Previews/Draft/iphone.{scheme}.png",
    "ios-email": "apps/ios/Snapshots/Feedback/Previews/Email/iphone.{scheme}.png",
    "ios-sent": "apps/ios/Snapshots/Feedback/Previews/Sent feedback/iphone.{scheme}.png",
    "ios-conversation": "apps/ios/Snapshots/Feedback/Previews/Conversation/iphone.{scheme}.png",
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


(out / "app").mkdir(exist_ok=True)
for asset in ("index.html", "studio.css", "studio.js", "bundle.js"):
    shutil.copy(Path("apps/web") / asset, out / "app" / asset)
little_list = Path("web/examples/little-list")
for folder, pattern in [("spec", "**/*.json"), ("web", "*.js"), ("web/vendor", "*.js"), (little_list, "demo.js")]:
    for asset in Path(folder).glob(pattern):
        if asset.is_symlink():
            raise ValueError(f"Refusing to publish symlink {asset}")
        (out / asset).parent.mkdir(exist_ok=True, parents=True)
        shutil.copy(asset, out / asset)
shutil.copy("LICENSE", out / "LICENSE.txt")
(out / "brand").mkdir(exist_ok=True)
for name in ("icon", "ufb", "gus"):
    artwork = Path(f"site/brand/{name}.svg").read_text()
    (out / f"brand/{name}.svg").write_text(artwork)
    (out / f"brand/{name}-paper.svg").write_text(artwork.replace("#162335", "#F3F1EB"))

for src in [
    "site/style.css",
    "site/search.js",
    "site/screens.js",
    "site/docs.js",
    "site/feedback.js",
    "site/oauth-client.json",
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
web_version = json.loads(Path("web/package.json").read_text())["version"]
for entry in catalog:
    assert Path(entry["entry"]).exists()
    # The web SDK is released on its own, so it has its own version.
    version = web_version if entry["entry"].startswith("web/") else __version__
    entry.update(version=version, stability="alpha", spec=EDITION)
(out / "registry.json").write_text(json.dumps(catalog, indent=2))
(out / "filter.js").write_text("""
const input = document.querySelector('#filter');
input.addEventListener('input',()=>{
  let count=0;
  for(const card of document.querySelectorAll('article')){
    card.hidden=!card.textContent.toLowerCase().includes(input.value.toLowerCase());
    if(!card.hidden) count++;
  }
  document.querySelector('#results').textContent=count ? count+(count===1?' component':' components') : 'No components match. Try another word.';
});
""")


def cards():
    content = f'<input type="search" id="filter" placeholder="Search Swift, receiver, JavaScript…" aria-label="Search components"><small id="results" aria-live="polite">{len(catalog)} components</small><div class="catalog">'
    for row in catalog:
        e = {k: escape(v) for k, v in row.items()}
        content += """<article><h3><a href="{guide}.html">{name}</a></h3><small>{kind} · {stack}</small>
        <p>{use}</p><p>Data: {data}</p><code>{entry}</code></article>""".format(**e)
    return content + '</div><script src="filter.js"></script>'


def spec_source(slug):
    """Read a spec page, pointing its links at the built pages and schemas."""
    text = Path(f"spec/{slug}.md").read_text()
    text = re.sub(r"\]\(([a-z]+)\.md", r"](\1.html", text)
    return re.sub(r"\]\(((?:examples/)?[a-z.]+\.json)\)", r"](spec/\1)", text)


search_button = Path("site/search.html").read_text()
search_dialog = Path("site/search-dialog.html").read_text()
feedback_template = Path("site/feedback.html").read_text()


def feedback(page):
    return feedback_template.format(
        page=escape(page),
        version=__version__,
        bridge=" data-bridge" if Path("web/bridge.js").is_file() else "",
    )


# The web composer's icons, so that pages and tools draw the same ones.
icons = dict(re.findall(r'^  (\w+): "([^"]+)",$', Path("web/icons.js").read_text(), re.M))


def icon(match):
    return (f'<svg class="icon" aria-hidden="true" width="22" height="22" viewBox="0 0 20 20" fill="none" '
            f'stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round">'
            f'<path d="{icons[match[1]]}"/></svg>')


def anchors(body):
    """Give sections a link of their own, and list the top ones."""
    contents = []

    def heading(match):
        level, name, text = match.groups()
        plain = re.sub(r"<[^>]+>", "", text)
        if level == "2":
            contents.append(f'<a href="#{name}">{plain}</a>')
        return (f'<h{level} id="{name}">{text}<a class="anchor" href="#{name}" '
                f'aria-label="Link to {plain.replace(chr(34), "&quot;")}"></a></h{level}>')

    body = re.sub(r'<h([23]) id="([^"]+)">(.*?)</h\1>', heading, body, flags=re.S)
    return body, "".join(contents) if len(contents) > 1 else ""


def neighbors(slug):
    order = list(sections)
    at = order.index(slug)
    links = []
    if at:
        links.append(f'<a rel="prev" href="{order[at - 1]}.html"><small>Previous</small>{escape(sections[order[at - 1]])}</a>')
    if at + 1 < len(order):
        links.append(f'<a rel="next" href="{order[at + 1]}.html"><small>Next</small>{escape(sections[order[at + 1]])}</a>')
    return '<nav class="around" aria-label="More pages" data-pagefind-ignore>' + "".join(links) + "</nav>"


def summary(content):
    """Describe a page by its first paragraph, for search engines and link previews."""
    # Every spec page opens with the date of its edition, which says nothing about the page.
    first = re.search(r"<p>(?!Edition )(.*?)</p>", content, re.S) or re.search(r"<p[^>]*>(.*?)</p>", content, re.S)
    text = " ".join(re.sub(r"<[^>]+>", "", first[1]).split())
    return text if len(text) <= 200 else text[:200].rsplit(" ", 1)[0] + "…"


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
        ' aria-current="true"' if slug in sections else ""
    )
    if slug in sections:
        content = spec_source(slug) if slug in spec else Path(f"docs/{slug}.md").read_text()
        if slug == "web":
            content = content.replace("<!-- embed-sizes -->", embed_sizes())
        body = markdown.markdown(
            content, extensions=["tables", "fenced_code", "codehilite", "toc"],
            extension_configs={"codehilite": {"guess_lang": False}},
        )
        body = re.sub(r'<img class="screen" src="screens/([a-z-]+)\.png"[^>]*>', picture, body)
        references = {
            "android": [("Dokka", "android/index.html")],
            "python": [("Python API", "python.html")],
            "web": [("JSDoc", "web/index.html")],
            "swift": [("DocC", "swift/documentation/ufb/index.html")],
            "go": [("Go documentation", "go.html"), ("Sink API", "sink.html"), ("Local site API", "receiver.html")],
        }
        for label, target in references.get(slug, []):
            if (out / "api" / target).is_file():
                target = target.removesuffix("index.html")
                body = body.replace(
                    "</h1>", f'</h1><p><a href="api/{target}">{label} →</a></p>', 1
                )
        body, contents = anchors(body)
        group = next(label for label, pages in groups.items() if slug in pages)
        current = f'aria-current="page">{escape(title)}</a>'
        sidebar = directory.replace(current, f'{current}<div class="contents">{contents}</div>') if contents else directory
        # Phones have no sidebar, so the page's sections fold up above it.
        folded = f'<details class="on-page"><summary>On this page</summary><div class="contents">{contents}</div></details>' if contents else ""
        content = (f'<div class="docs"><aside><div class="sidebar" role="navigation" aria-label="Documentation">{sidebar}</div></aside>'
                   f'{folded}<div class="copy"><small data-pagefind-ignore="index" data-pagefind-meta="group:{escape(group)}">{escape(group)} · Unstable {EDITION}</small>'
                   f'{body}{cards() if slug == "registry" else ""}{neighbors(slug)}</div></div>')
    elif slug == "demo":
        content = (little_list / "demo.html").read_text()
    else:
        content = re.sub(r"<!-- icon:(\w+) -->", icon, Path(f"site/{slug}.html").read_text())
    about = escape(summary(content))
    helper = '<script type="module" src="docs.js"></script>' if slug in sections else ""
    viewer = '<script type="module" src="screens.js"></script>' if '<img class="screen"' in content else ""
    (out / f"{slug}.html").write_text(f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title} · Universal Feedback Bus</title><link rel="stylesheet" href="style.css">
<meta name="description" content="{about}">
<meta property="og:title" content="{title} · Universal Feedback Bus"><meta property="og:description" content="{about}">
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
{links(dict(demo="Demo"))}
<a class="github" href="{REPOSITORY}" aria-label="GitHub" title="GitHub"><svg viewBox="0 0 16 16" width="20" height="20" fill="currentColor" aria-hidden="true"><path d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27s1.36.09 2 .27c1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.01 8.01 0 0 0 16 8c0-4.42-3.58-8-8-8Z"/></svg></a>
{feedback(title)}</div></nav></header>
<main class="wrap">{content}</main>
{search_dialog}{helper}{viewer}
<footer><div class="wrap between"><span>Universal Feedback Bus · Unstable draft {EDITION}</span>
<span class="footer-links"><a href="{REPOSITORY}">GitHub</a><a href="spec/openapi.json">OpenAPI 3.1</a><a href="spec/feedback.schema.json">JSON Schema</a><a href="LICENSE.txt">MIT license</a></span></div></footer></body></html>""")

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
        parser.feed((out / f"{slug}.html").read_text().split('<div class="copy">', 1)[1].split('<nav class="around"', 1)[0])
        group = next(label for label, pages in groups.items() if slug in pages)
        fallback.append([slug + ".html", title, group, " ".join(parser.words)])
    local_index.write_text(json.dumps(fallback))
