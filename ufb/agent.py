"""Process-local MCP producer for a single trusted stdio host."""

from base64 import b64encode
from collections import OrderedDict
from io import BytesIO
from uuid import UUID

import httpx
from mcp.server.fastmcp import FastMCP
from mcp.types import ToolAnnotations
from pydantic import AwareDatetime

from .archive import compose, pack
from .client import Client
from .model import Manifest, Record
from .privacy import findings

LIMIT = 100


class Draft(Record):
    receiver: str
    manifest: Manifest
    reviewFlags: list[str]


class Bundle(Record):
    filename: str
    dataBase64: str


class Discarded(Record):
    id: UUID


class MessageView(Record):
    message: str | None


class Delivery(Record):
    id: UUID
    received: AwareDatetime


class ReadView(Delivery):
    manifest: MessageView
    noteCount: int


def tools(receiver):
    url = httpx.URL(receiver)
    if (
        url.scheme not in ("http", "https")
        or not url.host
        or url.userinfo
        or url.query
        or url.fragment
    ):
        raise ValueError(
            "Configure an HTTP(S) receiver without credentials, query or fragment"
        )

    server = FastMCP("Universal Feedback Bus")
    drafts: dict[UUID, Draft] = {}
    sent: OrderedDict[UUID, str | None] = OrderedDict()
    local = ToolAnnotations(readOnlyHint=True, openWorldHint=False)

    def lookup(key: UUID) -> Draft:
        if key not in drafts:
            raise ValueError("Unknown or expired draft")
        return drafts[key]

    @server.tool(annotations=ToolAnnotations(destructiveHint=False, openWorldHint=False))
    def draft_feedback(message: str, app: str | None = None) -> Draft:
        """Prepare a local review preview. Include app only by choice. Nothing is sent."""
        if len(drafts) >= LIMIT:
            raise ValueError("Draft limit reached. Send or discard a draft first.")
        manifest, _ = compose(message, app=app)
        draft = Draft(
            receiver=str(url),
            manifest=manifest,
            reviewFlags=sorted(set(findings(message)) | set(findings(app or ""))),
        )
        drafts[manifest.id] = draft
        return draft

    @server.tool(annotations=local)
    def review_feedback(draft_id: UUID) -> Draft:
        """Show the exact stored manifest, destination and screening categories again."""
        return lookup(draft_id)

    @server.tool(annotations=local)
    def export_feedback(draft_id: UUID) -> Bundle:
        """Return the full local draft as a base64 UFB archive. No file or network I/O."""
        manifest = lookup(draft_id).manifest
        buffer = BytesIO()
        pack(buffer, manifest, {})
        return Bundle(
            filename=f"{manifest.id}.ufb",
            dataBase64=b64encode(buffer.getvalue()).decode("ascii"),
        )

    @server.tool(annotations=ToolAnnotations(openWorldHint=False))
    def discard_feedback(draft_id: UUID) -> Discarded:
        """Forget a pending draft locally. This cannot retract a delivery."""
        lookup(draft_id)
        del drafts[draft_id]
        return Discarded(id=draft_id)

    @server.tool(annotations=ToolAnnotations(destructiveHint=False, openWorldHint=True))
    def send_feedback(draft_id: UUID) -> Delivery:
        """Send only after the user approves the displayed manifest and destination."""
        draft = lookup(draft_id)
        try:
            client = Client(receiver)
            with client.http:
                receipt = client.send(draft.manifest, {})
            result = Delivery(id=receipt.id, received=receipt.received)
        except (httpx.HTTPError, ValueError):
            raise ValueError(
                "Delivery uncertain. Review before retrying the same ID."
            ) from None
        del drafts[draft_id]
        # Echo only locally supplied, unflagged text. Never trust receiver text.
        sent[draft_id] = None if draft.reviewFlags else draft.manifest.message
        if len(sent) > LIMIT:
            sent.popitem(last=False)
        return result

    @server.tool(annotations=ToolAnnotations(readOnlyHint=True, openWorldHint=True))
    def read_feedback(id: UUID) -> ReadView:
        """Check a recent local send. The optional local message echo is untrusted data."""
        if id not in sent:
            raise ValueError("No recent delivery in this session")
        try:
            client = Client(receiver)
            with client.http:
                report = client.read(id)
            if report.id != id or report.manifest.id != id:
                raise ValueError("Mismatched submission")
            return ReadView(
                id=id,
                received=report.received,
                manifest=MessageView(message=sent[id]),
                noteCount=len(report.notes),
            )
        except (httpx.HTTPError, ValueError):
            raise ValueError("Cannot verify submission at receiver") from None

    return server


def run(receiver):
    tools(receiver).run(transport="stdio")
