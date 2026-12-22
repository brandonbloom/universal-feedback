"""Generate local SDK references using the installed language toolchains."""

import pydoc
import shutil
from html import escape
from pathlib import Path
from subprocess import check_output, run

out = Path("dist/api")
out.mkdir(exist_ok=True, parents=True)
dokka = Path("android/build/dokka/html")
if (dokka / "index.html").is_file():
    shutil.copytree(dokka, out / "android", dirs_exist_ok=True)
python_docs = "\n".join(
    pydoc.render_doc(module, renderer=pydoc.plaintext).split("\nFILE\n")[0]
    for module in ("ufb.archive", "ufb.client", "ufb.send_checks")
)
(out / "python.html").write_text(f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>UFB · Python API</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<link rel="stylesheet" href="/style.css"></head>
<body><main class="wrap copy"><a href="/python.html">← Python SDK</a>
<h1>Python API</h1><pre>{escape(python_docs)}</pre></main></body></html>""")

for package, name in [(".", "go"), ("./sink", "sink"), ("./receiver", "receiver")]:
    package_name = "ufb" if name == "go" else name
    docs = check_output(["go", "doc", "-all", package], text=True)
    (out / f"{name}.html").write_text(f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>UFB · Go {name}</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<link rel="stylesheet" href="/style.css"></head>
<body><main class="wrap copy"><a href="/go.html">← Go SDK</a>
<h1>Go · {package_name}</h1><pre>{escape(docs)}</pre></main></body></html>""")

run(
    [
        "web/node_modules/.bin/jsdoc",
        "-d",
        str(out / "web"),
        "web/report.js",
        "web/sink.js",
        "web/client.js",
        "web/discovery.js",
        "web/mail.js",
        "web/send-checks.js",
        "web/collect.js",
        "web/extension.js",
        "web/privacy.js",
        "web/embed.js",
        "web/archive.js",
    ],
    check=True,
)
run(
    [
        "swift",
        "package",
        "--package-path",
        "swift",
        "dump-symbol-graph",
        "--minimum-access-level",
        "public",
    ],
    check=True,
)
graphs = Path("swift/.build/ufb-public-symbols")
graphs.mkdir(exist_ok=True)
shutil.copy("swift/.build/out/symbolgraph/UFB.symbols.json", graphs)
run(
    [
        "xcrun",
        "docc",
        "convert",
        "swift/Sources/UFB/UFB.docc",
        "--additional-symbol-graph-dir",
        str(graphs),
        "--hosting-base-path",
        "api/swift",
        "--transform-for-static-hosting",
        "--output-path",
        str(out / "swift"),
    ],
    check=True,
)

# DocC emits an inline base URL. Keep both receivers' script policies intact.
swift = out / "swift"
bootstrap = 'var baseUrl = "/api/swift/"'
(swift / "base.js").write_text(bootstrap)
for page in swift.rglob("index.html"):
    html = page.read_text()
    page.write_text(
        html.replace(
            f"<script>{bootstrap}</script>",
            '<script src="/api/swift/base.js"></script>',
        )
    )
