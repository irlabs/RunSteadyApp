import pytest
from conftest import make_event

from runsteady_server.api import ROUTES, handle, merge_routes


def test_health():
    response = handle(make_event("GET", "/health"), {})
    assert response["statusCode"] == 200
    assert '"service": "api"' in response["body"]


@pytest.mark.parametrize("path", ["/coach", "/register", "/run-ended", "/run-received"])
def test_serves_every_service_and_denies_by_default(path):
    assert (("POST", path)) in ROUTES
    assert handle(make_event("POST", path, {}), {})["statusCode"] == 401


def test_unknown_path_is_404():
    assert handle(make_event("GET", "/nope"), {})["statusCode"] == 404
    assert handle(make_event("POST", "/checkin-done", {}), {})["statusCode"] == 404


def test_merge_refuses_a_route_claimed_twice():
    def route(_event):
        return {}

    with pytest.raises(ValueError, match="POST /x"):
        merge_routes({("POST", "/x"): route}, {("POST", "/x"): route})
