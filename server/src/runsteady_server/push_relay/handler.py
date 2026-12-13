"""Check-in push relay (LAUNCH K3).

- POST /register      phone: APNs device token + install id/secret
- POST /run-ended     watch (background URLSession): install id, run id, end time → alert push
- POST /checkin-done  phone: cancels the pending reminder
- handle_cron         Scaleway CRON trigger: sends due reminders (~2 h after run end)

APNs auth key (.p8) only on the server. Stores ids and an end time only,
no health data, deleted after a day (K5).
"""

from ..auth import require_caller
from ..http import Event, Response, Route, json_body, json_response


def _not_yet(event: Event) -> Response:
    require_caller(event)
    json_body(event)
    # TODO(K3): implement once storage and the APNs client are chosen.
    return json_response(501, {"error": "push relay not implemented yet"})


ROUTES: dict[tuple[str, str], Route] = {
    ("POST", "/register"): _not_yet,
    ("POST", "/run-ended"): _not_yet,
    ("POST", "/checkin-done"): _not_yet,
}


def handle_cron(_event: Event, _context: dict) -> Response:
    """Entry point for the CRON trigger (function `push-cron`, same zip)."""
    # TODO(K3): send reminder pushes that are due and not cancelled.
    return json_response(200, {"sent": 0})
