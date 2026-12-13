"""Helpers for the Scaleway Functions HTTP event/response shape.

Event: {"path", "httpMethod", "headers", "queryStringParameters", "body", "isBase64Encoded"?}
Response: {"statusCode", "headers", "body"}
"""

import base64
import json
from collections.abc import Callable
from typing import Any

Event = dict[str, Any]
Response = dict[str, Any]
Route = Callable[[Event], Response]


class HTTPError(Exception):
    def __init__(self, status: int, message: str) -> None:
        super().__init__(message)
        self.status = status
        self.message = message


def json_response(status: int, payload: Any) -> Response:
    return {
        "statusCode": status,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(payload),
    }


def error_response(status: int, message: str) -> Response:
    return json_response(status, {"error": message})


def header(event: Event, name: str) -> str | None:
    """Case-insensitive header lookup."""
    wanted = name.lower()
    for key, value in (event.get("headers") or {}).items():
        if key.lower() == wanted:
            return value
    return None


def json_body(event: Event) -> dict[str, Any]:
    raw = event.get("body") or ""
    if event.get("isBase64Encoded"):
        raw = base64.b64decode(raw).decode("utf-8")
    try:
        data = json.loads(raw) if raw else {}
    except json.JSONDecodeError as e:
        raise HTTPError(400, "body is not valid JSON") from e
    if not isinstance(data, dict):
        raise HTTPError(400, "body must be a JSON object")
    return data


def dispatch(event: Event, routes: dict[tuple[str, str], Route]) -> Response:
    """Route on (method, path). One function can serve several endpoints."""
    method = (event.get("httpMethod") or "GET").upper()
    path = "/" + (event.get("path") or "/").strip("/")
    route = routes.get((method, path))
    if route is None:
        known_paths = {p for (_, p) in routes}
        status = 405 if path in known_paths else 404
        return error_response(status, f"no route for {method} {path}")
    try:
        return route(event)
    except HTTPError as e:
        return error_response(e.status, e.message)
