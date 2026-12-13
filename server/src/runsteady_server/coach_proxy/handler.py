"""Coach proxy (LAUNCH C1): the app's only way to the LLM.

The model API key lives only here (Scaleway Secret Manager → env var).
Logs leave out message content.
"""

from datetime import UTC, datetime

from ..auth import require_install
from ..http import Event, Response, Route, json_body, json_response
from ..store import store_from_env


def _coach(event: Event) -> Response:
    store = store_from_env()
    try:
        require_install(event, store, datetime.now(UTC))
    finally:
        store.close()
    _request = json_body(event)
    # TODO(C1): validate request, forward to the model API.
    return json_response(501, {"error": "coach proxy not implemented yet"})


ROUTES: dict[tuple[str, str], Route] = {
    ("POST", "/coach"): _coach,
}
