"""One operator MCP call. No fallback destination or persistent transcript."""

import argparse
import asyncio
import json
import os
from pathlib import Path

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client


async def call(tool, arguments):
    root = Path(__file__).resolve().parents[4]
    server = StdioServerParameters(
        env={"UFB_CONFIRMED_REVISION": os.getenv("UFB_CONFIRMED_REVISION", "")},
        command=str(root / "bin" / "ufb"),
        args=["mcp", "-receiver", os.environ["UFB_QUEUE_URL"],
              "-queue", os.environ["UFB_QUEUE_DIR"]],
    )
    async with stdio_client(server) as (rx, tx), ClientSession(rx, tx) as session:
        await session.initialize()
        result = await session.call_tool(tool, arguments)
        if result.isError or result.structuredContent is None:
            raise RuntimeError("Queue call failed. Check the receiver and poll revision.")
        return result.structuredContent


def main():
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="action", required=True)
    commands.add_parser("poll")
    resolve = commands.add_parser("resolve")
    resolve.add_argument("id")
    resolve.add_argument("revision")
    resolve.add_argument("outcome", choices=("landed", "skipped", "waiting"))
    resolve.add_argument("commit", nargs="?")
    options = vars(parser.parse_args())
    tool = options.pop("action") + "_feedback"
    args = {k: v for k, v in options.items() if v is not None}
    print(json.dumps(asyncio.run(call(tool, args)), ensure_ascii=False))


if __name__ == "__main__":
    main()
