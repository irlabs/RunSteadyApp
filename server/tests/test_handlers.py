from conftest import make_event

from runsteady_server.api import handle


def test_invalid_json_is_400(app):
    event = {**make_event("POST", "/register", headers=app.headers), "body": "{not json"}
    assert handle(event, {})["statusCode"] == 400
