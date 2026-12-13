import pytest
from conftest import make_event

from runsteady_server.coach_proxy.handler import handle as coach
from runsteady_server.push_relay.handler import handle as relay
from runsteady_server.push_relay.handler import handle_cron


@pytest.mark.parametrize("handler", [coach, relay])
def test_health_needs_no_auth(handler):
    assert handler(make_event("GET", "/health"), {})["statusCode"] == 200


@pytest.mark.parametrize(
    ("handler", "path"),
    [(coach, "/coach"), (relay, "/register"), (relay, "/run-ended"), (relay, "/checkin-done")],
)
def test_endpoints_deny_by_default(handler, path):
    assert handler(make_event("POST", path, {}), {})["statusCode"] == 401


def test_invalid_json_is_400(allow_unauthenticated):
    event = {**make_event("POST", "/coach"), "body": "{not json"}
    assert coach(event, {})["statusCode"] == 400


def test_unimplemented_endpoints_say_so(allow_unauthenticated):
    assert coach(make_event("POST", "/coach", {}), {})["statusCode"] == 501
    assert relay(make_event("POST", "/run-ended", {}), {})["statusCode"] == 501


def test_cron_runs():
    assert handle_cron({}, {})["statusCode"] == 200
