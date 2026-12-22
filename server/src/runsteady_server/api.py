"""The one public HTTP function `api` (https://api.runsteady.irlabs.nl).

Scaleway binds a custom domain to a single function, so every service's
routes are served from here. Each service only exports its ROUTES.
"""

from .coach_proxy.handler import ROUTES as COACH_ROUTES
from .http import Event, Response, Route, dispatch, json_response
from .push_relay.handler import ROUTES as RELAY_ROUTES
from .push_relay.handler import handle_cron  # noqa: F401  (re-exported for the CRON function)
from .reports.handler import ROUTES as REPORT_ROUTES

Routes = dict[tuple[str, str], Route]


def merge_routes(*tables: Routes) -> Routes:
    """Combine route tables; a (method, path) claimed twice is a bug, not an override."""
    merged: Routes = {}
    for table in tables:
        for key, route in table.items():
            if key in merged:
                raise ValueError(f"route {key[0]} {key[1]} defined twice")
            merged[key] = route
    return merged


def _health(_event: Event) -> Response:
    return json_response(200, {"ok": True, "service": "api"})


ROUTES: Routes = merge_routes({("GET", "/health"): _health}, COACH_ROUTES, RELAY_ROUTES,
                              REPORT_ROUTES)


def handle(event: Event, _context: dict) -> Response:
    return dispatch(event, ROUTES)
