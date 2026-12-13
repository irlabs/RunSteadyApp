from conftest import call, make_event

from runsteady_server.api import handle

TOKEN = "ab" * 32


def test_coach_needs_a_registered_install(app):
    assert call("/coach", {}, app.headers)[0] == 401
    assert call("/register", {"device_token": TOKEN, "environment": "sandbox"}, app.headers)[0] == 200
    assert call("/coach", {}, app.headers)[0] == 501


def test_invalid_json_is_400(app):
    call("/register", {"device_token": TOKEN, "environment": "sandbox"}, app.headers)
    event = {**make_event("POST", "/coach", headers=app.headers), "body": "{not json"}
    assert handle(event, {})["statusCode"] == 400
