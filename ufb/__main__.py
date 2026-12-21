import argparse
import json
import os

from .archive import compose, pack, unpack
from .client import Client

p = argparse.ArgumentParser(prog="ufb")
p.add_argument("--receiver", default=os.getenv("UFB_URL", "http://127.0.0.1:8787"))
commands = p.add_subparsers(dest="action", required=True)
for op in [
    "pack",
    "inspect",
    "screen",
    "send",
    "history",
    "read",
    "note",
    "serve",
]:
    c = commands.add_parser(op)
    if op in ["pack", "inspect", "screen", "send"]:
        c.add_argument("path")
    if op == "pack":
        c.add_argument("--message")
        c.add_argument("--subject")
        c.add_argument("--app")
        c.add_argument("--reporting-app", default=argparse.SUPPRESS)
        c.add_argument("--reporting-app-version", default=argparse.SUPPRESS)
        c.add_argument("--file", action="append", default=[])
    if op in ["read", "note"]:
        c.add_argument("id")
    if op == "note":
        c.add_argument("message")
a = p.parse_args()
if a.action == "serve":
    import uvicorn

    uvicorn.run(
        "ufb.server:local", factory=True, host="127.0.0.1", port=8787, access_log=False
    )
elif a.action == "pack":
    reporting = {k: v for k, v in vars(a).items() if k.startswith("reporting_")}
    pack(a.path, *compose(a.message, a.file, a.app, subject=a.subject, **reporting))
elif a.action == "screen":
    from .privacy import machine_view

    print(json.dumps(machine_view(*unpack(a.path))))
elif a.action == "inspect":
    print(unpack(a.path)[0].model_dump_json(indent=2, exclude_none=True))
else:
    client = Client(a.receiver)
    if a.action == "send":
        print(client.send(*unpack(a.path)).model_dump_json())
    elif a.action == "read":
        print(client.read(a.id).model_dump_json(indent=2))
    elif a.action == "note":
        print(json.dumps(client.note(a.id, a.message)))
    else:
        print(json.dumps(client.request("history"), indent=2))
