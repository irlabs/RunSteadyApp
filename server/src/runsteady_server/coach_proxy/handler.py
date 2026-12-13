"""Coach proxy (LAUNCH C1): the app's only way to the LLM.

The model API key lives only here (Scaleway Secret Manager → env var).
Logs leave out message content.
"""

from ..auth import require_caller
from ..http import Event, Response, Route, dispatch, json_body, json_response


def _health(_event: Event) -> Response:
    return json_response(200, {"ok": True, "service": "coach-proxy"})


def _coach(event: Event) -> Response:
    require_caller(event)
    _request = json_body(event)
    # TODO(C1): validate request, rate limit per install, forward to the model API.
    return json_response(501, {"error": "coach proxy not implemented yet"})


ROUTES: dict[tuple[str, str], Route] = {
    ("GET", "/health"): _health,
    ("POST", "/coach"): _coach,
}


def handle(event: Event, _context: dict) -> Response:
    return dispatch(event, ROUTES)
