"""Diagnostics reports (DR4). Install credentials on every route (auth.py), the reporter id in the
body or the X-Reporter-Id header. The two never end up in one place: objects carry the reporter id
only, and no log line has both.

- PUT    /reports/<session-id>           phone: {schema_version, reporter_id, session_id, day, gzip}
- PUT    /reports/<session-id>/feedback  the same plus created_at (yyyymmddThhmmssZ)
- DELETE /reports                        opt-out: everything under X-Reporter-Id

`gzip` is the base64 of the gzipped JSON. Only the envelope is checked; the content is encrypted and
stored as is. Sending one again overwrites it. Nothing here opens the content, and once stored
nothing here can (crypto.py).
"""

import base64
import binascii
import re
import uuid

from ..auth import require_install
from ..http import Event, HTTPError, Response, Route, header, json_body, json_response
from ..push_relay.handler import log, now, short, with_store
from ..store import RelayStore
from . import crypto
from .bucket import PREFIX, Bucket, bucket_from_env

SCHEMA_VERSIONS = range(1, 2)
MAX_GZIP = 1_000_000
REPORTER_HEADER = "X-Reporter-Id"

_DAY = re.compile(r"\d{4}-\d{2}-\d{2}", re.ASCII)
_STAMP = re.compile(r"\d{8}T\d{6}Z", re.ASCII)


def _uuid(value: object, name: str) -> str:
    try:
        return str(uuid.UUID(value if isinstance(value, str) else ""))
    except ValueError as e:
        raise HTTPError(422, f"{name} must be a UUID") from e


def _match(pattern: re.Pattern, value: object, name: str) -> str:
    if not isinstance(value, str) or not pattern.fullmatch(value):
        raise HTTPError(422, f"{name} is malformed")
    return value


def _bucket() -> Bucket:
    if (bucket := bucket_from_env()) is None:
        # 5xx: the phone keeps its reports and tries again later.
        raise HTTPError(503, "reports are not configured")
    return bucket


def _store(name: str, content: bytes) -> None:
    if (key := crypto.public_key()) is None:
        raise HTTPError(503, "reports are not configured")
    _bucket().put(name, crypto.encrypt(key, name, content))


def _envelope(event: Event) -> tuple[dict, str, str, bytes]:
    """The checked envelope: body, reporter id, session id, gzipped content."""
    # base64 grows by a third; refuse before parsing anything huge.
    if len(event.get("body") or "") > MAX_GZIP * 2:
        raise HTTPError(413, "report too big")
    body = json_body(event)
    version = body.get("schema_version")
    if type(version) is not int or version not in SCHEMA_VERSIONS:
        raise HTTPError(422, "unknown schema_version")
    reporter = _uuid(body.get("reporter_id"), "reporter_id")
    session = _uuid(event["params"]["session"], "session id")
    if _uuid(body.get("session_id"), "session_id") != session:
        raise HTTPError(422, "session_id differs from the path")
    try:
        content = base64.b64decode(body.get("gzip") or "", validate=True)
    except (binascii.Error, TypeError, ValueError) as e:
        raise HTTPError(422, "gzip is not base64") from e
    if len(content) > MAX_GZIP:
        raise HTTPError(413, "report too big")
    if content[:2] != b"\x1f\x8b":
        raise HTTPError(422, "gzip is not gzip")
    return body, reporter, session, content


@with_store
def put_report(event: Event, store: RelayStore) -> Response:
    require_install(event, store, now())
    body, reporter, session, content = _envelope(event)
    day = _match(_DAY, body.get("day"), "day")
    _store(f"{PREFIX}{reporter}/{day}-{session}.json", content)
    log("report", reporter=short(reporter), session=short(session), bytes=len(content))
    return json_response(200, {"ok": True})


@with_store
def put_feedback(event: Event, store: RelayStore) -> Response:
    require_install(event, store, now())
    body, reporter, session, content = _envelope(event)
    stamp = _match(_STAMP, body.get("created_at"), "created_at")
    _store(f"{PREFIX}{reporter}/feedback/{session}-{stamp}.json", content)
    # K0g watches for this line: someone wrote something.
    log("feedback", reporter=short(reporter), session=short(session))
    return json_response(200, {"ok": True})


@with_store
def delete_reports(event: Event, store: RelayStore) -> Response:
    require_install(event, store, now())
    reporter = _uuid(header(event, REPORTER_HEADER), REPORTER_HEADER)
    bucket = _bucket()
    names = [name for name, _ in bucket.objects(f"{PREFIX}{reporter}/")]
    for name in names:
        bucket.delete(name)
    log("reports-deleted", reporter=short(reporter), count=len(names))
    return json_response(200, {"ok": True, "deleted": len(names)})


ROUTES: dict[tuple[str, str], Route] = {
    ("PUT", "/reports/{session}"): put_report,
    ("PUT", "/reports/{session}/feedback"): put_feedback,
    ("DELETE", "/reports"): delete_reports,
}
