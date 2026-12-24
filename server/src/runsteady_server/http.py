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
    """`reason`: a fixed word the app acts on (the coach), next to the message for people."""

    def __init__(self, status: int, message: str, reason: str | None = None) -> None:
        super().__init__(message)
        self.status = status
        self.message = message
        self.reason = reason


def json_response(status: int, payload: Any) -> Response:
    return {
        "statusCode": status,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(payload),
    }


def error_response(status: int, message: str, reason: str | None = None) -> Response:
    return json_response(status, {"error": message} | ({"reason": reason} if reason else {}))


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


def _match(pattern: str, path: str) -> dict[str, str] | None:
    """The values of a pattern's `{name}` segments, or None when `path` doesn't fit it."""
    wanted, given = pattern.split("/"), path.split("/")
    if len(wanted) != len(given):
        return None
    params = {}
    for want, value in zip(wanted, given, strict=True):
        if want.startswith("{") and value:
            params[want.strip("{}")] = value
        elif want != value:
            return None
    return params


def dispatch(event: Event, routes: dict[tuple[str, str], Route]) -> Response:
    """Route on (method, path). One function can serve several endpoints. A `{name}` segment in a
    route's path matches any one segment; the route finds it in `event["params"]`. `event["route"]`
    is the path as in `routes`: without ids, so fit for the log."""
    method = (event.get("httpMethod") or "GET").upper()
    path = "/" + (event.get("path") or "/").strip("/")
    matches = [(m, pattern, params, route) for (m, pattern), route in routes.items()
               if (params := _match(pattern, path)) is not None]
    found = next((rest for m, *rest in matches if m == method), None)
    if found is None:
        return error_response(405 if matches else 404, f"no route for {method} {path}")
    pattern, params, route = found
    try:
        return route({**event, "route": pattern, "params": params})
    except HTTPError as e:
        return error_response(e.status, e.message, e.reason)
