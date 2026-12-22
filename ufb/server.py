"""Reference HTTP binding for one trusted local user."""

import os
from pathlib import Path
from uuid import UUID

from fastapi import Body, FastAPI, HTTPException, Query, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles
from starlette.middleware.trustedhost import TrustedHostMiddleware

from .model import (
    CHUNK,
    DESTINATION_SCHEMA,
    VERSION,
    Capabilities,
    Manifest,
    Note,
    PrivacyCheck,
    Progress,
    Receipt,
    Submission,
)
from .store import Conflict, Gone, Integrity, Missing, SQLiteStore, Store

ROOT = Path(__file__).resolve().parents[1]


def create(store: Store):
    app = FastAPI(
        title="UFB Protocol · unstable",
        version=VERSION,
        docs_url=None,
        redoc_url=None,
        openapi_url=None,
        responses={
            404: {"description": "Unknown ID"},
            409: {"description": "Conflict or incomplete"},
            410: {"description": "Excised"},
            413: {"description": "Too large"},
            422: {"description": "Invalid input or digest mismatch"},
        },
    )
    app.add_middleware(
        TrustedHostMiddleware, allowed_hosts=["localhost", "127.0.0.1", "testserver"]
    )

    @app.middleware("http")
    async def protect(request: Request, call_next):
        origin = request.headers.get("origin")
        discovery = request.method == "GET" and request.url.path == "/.well-known/ufb.json"
        if not discovery and (
            (origin and origin != str(request.base_url).rstrip("/"))
            or request.headers.get("sec-fetch-site") == "cross-site"
        ):
            return Response(status_code=403)
        if request.method in ("POST", "PUT"):
            limit = CHUNK if request.method == "PUT" else 131072
            if int(request.headers.get("content-length", limit + 1)) > limit:
                return Response(status_code=413)
        response = await call_next(request)
        if discovery:
            response.headers["Access-Control-Allow-Origin"] = "*"
        path = request.url.path
        connect = "connect-src 'self' https:; " if path in ("/app/", "/app/index.html") else ""
        if request.headers.get("host") in ("localhost:8787", "127.0.0.1:8787") and (
            path == "/" or path.count("/") == 1 and path.endswith(".html") and path != "/demo.html"
        ):
            connect = "connect-src 'self' http://127.0.0.1:57704/feedback http://127.0.0.1:57704/up/; "
        response.headers.update(
            {
                "Cache-Control": "no-store",
                "X-Content-Type-Options": "nosniff",
                "Content-Security-Policy": connect + "default-src 'self'; img-src 'self' blob: data:; media-src 'self' blob:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'; object-src 'none'",
            }
        )
        return response

    async def problem(request, err):
        status = {Missing: 404, Conflict: 409, Gone: 410, Integrity: 422}.get(
            type(err), 422
        )
        return JSONResponse({"detail": type(err).__name__}, status_code=status)

    for exc in (Missing, Conflict, Gone, Integrity, RequestValidationError):
        app.add_exception_handler(exc, problem)

    @app.get("/.well-known/ufb.json", operation_id="discover")
    def discover():
        """Describe the site's delivery methods and optional tracker."""
        return {
            "$schema": DESTINATION_SCHEMA,
            "delivery": [
                {"method": "resumable", "url": "/ufb", "auth": "none", "accepts": ["text", "files"]}
            ],
            "tracker": {"url": "/ufb/submissions", "auth": "none"},
        }

    @app.get("/ufb", operation_id="capabilities")
    def capabilities() -> Capabilities:
        return Capabilities()

    @app.post("/ufb/submissions", operation_id="submit")
    def submit(manifest: Manifest) -> Receipt:
        """Accept the reviewed manifest immediately. Reusing the same ID and content returns the first receipt."""
        return store.accept(manifest)

    @app.get("/ufb/submissions", operation_id="history")
    def history(limit: int = Query(50, ge=1, le=100)) -> list[Submission]:
        return store.recent(limit)

    @app.get("/ufb/submissions/{id}", operation_id="read")
    def read(id: UUID) -> Submission:
        return store.read(str(id))

    @app.get("/ufb/submissions/{id}/privacy", operation_id="privacy")
    def privacy(id: UUID) -> list[PrivacyCheck]:
        """Return category-only checks. Attachment and note positions start at one."""
        return store.privacy(str(id))

    @app.post("/ufb/submissions/{id}/notes", operation_id="addNote")
    def add_note(id: UUID, note: Note) -> Note:
        return store.append(str(id), note)

    @app.put("/ufb/submissions/{id}/artifacts/{part}", operation_id="upload")
    def upload(
        id: UUID,
        part: UUID,
        offset: int = Query(ge=0),
        data: bytes = Body(media_type="application/octet-stream"),
    ) -> Progress:
        """Append up to 1 MiB at the next byte offset. On digest mismatch the receiver resets this transfer."""
        if len(data) > CHUNK:
            raise HTTPException(413)
        return store.upload(str(id), str(part), offset, data)

    @app.get(
        "/ufb/submissions/{id}/artifacts/{part}",
        operation_id="download",
        response_class=Response,
        responses={
            200: {
                "content": {
                    "application/octet-stream": {
                        "schema": {"type": "string", "format": "binary"}
                    }
                }
            }
        },
    )
    def download(id: UUID, part: UUID):
        _, data = store.download(str(id), str(part))
        return Response(
            data,
            media_type="application/octet-stream",
            headers={"Content-Disposition": 'attachment; filename="evidence.bin"'},
        )

    @app.delete("/ufb/submissions/{id}", operation_id="excise", status_code=204)
    def excise(id: UUID):
        """Purge this local submission, keeping only its ID and receipt/excision timestamps."""
        store.excise(str(id))
        return Response(status_code=204)

    app.mount("/", StaticFiles(directory=ROOT / "dist", html=True, check_dir=False))
    return app


def local():
    return create(SQLiteStore(os.getenv("UFB_DB", "feedback.db")))
