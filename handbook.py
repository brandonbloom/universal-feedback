"""Render an offline review copy from the same generated documentation."""

import base64
import os
import re
from pathlib import Path

from site_sections import sections
from ufb.model import SDK

root = Path("dist")


def local_url(match):
    path = match[1]
    if "://" in path:
        return match[0]
    if ".html#" in path:
        return f'href="#{path.split("#", 1)[1]}"'
    if path.startswith("api/") or path == "app/":
        base = ("https://brandonbloom.github.io/universal-feedback/"
                if os.getenv("UFB_STATIC_SITE") == "1" else "http://127.0.0.1:8787/")
        return f'href="{base}{path}"'
    if path.endswith(".html"):
        return 'href="#' + path[:-5] + '"'
    if path.endswith(".json"):
        data = base64.b64encode((root / path).read_bytes()).decode()
        return (
            f'download="{Path(path).name}" href="data:application/json;base64,{data}"'
        )
    return match[0]


def embed_brand(match):
    image = base64.b64encode((root / match[2]).read_bytes()).decode()
    return f'{match[1]}="data:image/svg+xml;base64,{image}"'


def chapter(slug):
    html = (
        (root / (slug + ".html"))
        .read_text()
        .split('<div class="copy">', 1)[1]
        .split("</div></div></main>", 1)[0]
    )
    html = re.sub(
        r'<input type="search".*?</small>|<script.*?</script>',
        "",
        html,
        flags=re.DOTALL,
    )
    html = re.sub(r'href="([^"]+)"', local_url, html)
    def embed_screen(match):
        image = base64.b64encode((root / match[2]).read_bytes()).decode()
        return f'{match[1]}="data:image/png;base64,{image}"'

    html = re.sub(r'(src|srcset)="(screens/[a-z-]+[.]png)"', embed_screen, html)
    diagram = base64.b64encode((root / "model.svg").read_bytes()).decode()
    html = html.replace('src="model.svg"', f'src="data:image/svg+xml;base64,{diagram}"')
    return f'<section id="{slug}" class="copy">{html}<p><a href="#top">Back to contents ↑</a></p></section>'


content = "".join(chapter(page) for page in sections)
feedback = Path("site/feedback.html").read_text().format(
    page="Handbook", version=SDK, bridge=" data-bridge" if Path("web/bridge.js").is_file() else ""
)
links = " ".join(f'<a href="#{page}">{sections[page]}</a>' for page in sections)
css = (root / "style.css").read_text()
discovery = '<link rel="ufb" type="application/json" href=".well-known/ufb.json">' if os.getenv("UFB_STATIC_SITE") == "1" else ""
html = f"""<!doctype html><html lang="en"><head><title>UFB · Review handbook</title>
<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">{discovery}<style>{css}
.wrap{{max-width:880px}}section{{padding:40px 0;border-top:1px solid var(--rule)}}
@media print{{section{{break-before:page}}tr,pre{{break-inside:avoid}}pre{{white-space:pre-wrap}}}}
</style></head><body><main id="top" class="wrap"><picture class="brand">
  <source media="screen and (prefers-color-scheme: dark)" srcset="brand/ufb-paper.svg">
  <img src="brand/ufb.svg" alt="UFB">
</picture><nav>{links}{feedback}</nav>
<h1>Universal Feedback Bus</h1><p class="lead">First review · Offline handbook</p>
<p id="demo">The interactive demo is included in the project download. Follow the <a href="#start">local setup</a> to run it.</p>
{content}</main></body></html>"""
html = re.sub(r'(src|srcset|href)="(brand/[a-z-]+[.]svg)"', embed_brand, html)
(root / "handbook.html").write_text(html)
