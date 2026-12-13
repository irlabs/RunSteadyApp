from conftest import make_event

from runsteady_server.api import handle, handle_cron


def test_invalid_json_is_400(allow_unauthenticated):
    event = {**make_event("POST", "/coach"), "body": "{not json"}
    assert handle(event, {})["statusCode"] == 400


def test_unimplemented_endpoints_say_so(allow_unauthenticated):
    assert handle(make_event("POST", "/coach", {}), {})["statusCode"] == 501
    assert handle(make_event("POST", "/checkin-done", {}), {})["statusCode"] == 501


def test_cron_runs():
    assert handle_cron({}, {})["statusCode"] == 200
