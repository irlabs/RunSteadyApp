"""The one public HTTP function `api` (https://api.runsteady.irlabs.nl).

Scaleway binds a custom domain to a single function, so every service's
routes are served from here. Each service only exports its ROUTES.
"""

from .coach_proxy.handler import ROUTES as COACH_ROUTES
from .http import Event, Response, Route, dispatch, json_response
from .push_relay.apns import check_signing
from .push_relay.handler import ROUTES as RELAY_ROUTES
from .push_relay.handler import handle_cron, log  # noqa: F401  (handle_cron: for the CRON function)
from .reports.crypto import check_encryption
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
    """503 when `cryptography` can't load, or can't do what we need: the other routes still answer,
    but pushes or reports fail. deploy/deploy stops on it."""
    ok = True
    for what, check in (("signing", check_signing), ("encryption", check_encryption)):
        try:
            check()
        except Exception as e:  # noqa: BLE001  (whatever stops it from loading)
            log("health", **{what: "failed"}, error=type(e).__name__, detail=e)
            ok = False
    return json_response(200 if ok else 503, {"ok": ok, "service": "api"})


ROUTES: Routes = merge_routes({("GET", "/health"): _health}, COACH_ROUTES, RELAY_ROUTES,
                              REPORT_ROUTES)


def handle(event: Event, _context: dict) -> Response:
    return dispatch(event, ROUTES)
