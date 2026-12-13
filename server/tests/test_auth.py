import pytest
from conftest import make_event

from runsteady_server.auth import require_caller
from runsteady_server.http import HTTPError

TOKEN = "s3cret"


def bearer(token):
    return make_event("POST", "/register", {}, headers={"Authorization": f"Bearer {token}"})


@pytest.fixture
def spike_token(monkeypatch):
    monkeypatch.setenv("RUNSTEADY_SPIKE_TOKEN", TOKEN)
    monkeypatch.setenv("RUNSTEADY_ENV", "dev")


def test_spike_token_lets_the_caller_in(spike_token):
    require_caller(bearer(TOKEN))


@pytest.mark.parametrize("token", ["wrong", "", TOKEN + "x"])
def test_wrong_spike_token_is_refused(spike_token, token):
    with pytest.raises(HTTPError) as e:
        require_caller(bearer(token))
    assert e.value.status == 401


def test_spike_token_never_works_in_prod(spike_token, monkeypatch):
    monkeypatch.setenv("RUNSTEADY_ENV", "prod")
    with pytest.raises(HTTPError):
        require_caller(bearer(TOKEN))


def test_no_configured_token_refuses_an_empty_one(monkeypatch):
    monkeypatch.delenv("RUNSTEADY_SPIKE_TOKEN", raising=False)
    with pytest.raises(HTTPError):
        require_caller(bearer(""))
