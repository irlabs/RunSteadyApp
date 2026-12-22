import base64
import json

from conftest import make_event

from runsteady_server.http import dispatch, header, json_response

ROUTES = {("GET", "/ping"): lambda _e: json_response(200, {"pong": True})}


def test_routes_on_method_and_path():
    response = dispatch(make_event("GET", "/ping/"), ROUTES)
    assert response["statusCode"] == 200


def test_unknown_path_is_404_and_wrong_method_is_405():
    assert dispatch(make_event("GET", "/nope"), ROUTES)["statusCode"] == 404
    assert dispatch(make_event("POST", "/ping"), ROUTES)["statusCode"] == 405


def test_header_lookup_ignores_case():
    assert header(make_event("GET", "/", headers={"X-Install-Id": "abc"}), "x-install-id") == "abc"


def test_base64_body_is_decoded():
    from runsteady_server.http import json_body

    raw = base64.b64encode(json.dumps({"a": 1}).encode()).decode()
    event = {**make_event("POST", "/"), "body": raw, "isBase64Encoded": True}
    assert json_body(event) == {"a": 1}


def test_a_named_segment_matches_one_segment():
    routes = {("PUT", "/reports/{session}"): lambda e: json_response(200, e["params"]),
              ("DELETE", "/reports"): lambda _e: json_response(200, {})}
    assert json.loads(dispatch(make_event("PUT", "/reports/abc"), routes)["body"]) == {"session": "abc"}
    assert dispatch(make_event("PUT", "/reports"), routes)["statusCode"] == 405
    assert dispatch(make_event("GET", "/reports/abc"), routes)["statusCode"] == 405
    assert dispatch(make_event("PUT", "/reports/abc/more"), routes)["statusCode"] == 404
