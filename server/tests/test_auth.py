from datetime import UTC, datetime, timedelta

import pytest
from conftest import App, make_event

from runsteady_server import ratelimit
from runsteady_server.auth import register_install, require_install, secret_hash
from runsteady_server.http import HTTPError

NOW = datetime(2026, 12, 13, 12, 0, tzinfo=UTC)


def event(headers):
    return make_event("POST", "/x", {}, headers)


def status(fn):
    with pytest.raises(HTTPError) as e:
        fn()
    return e.value.status


def test_register_creates_an_unknown_install_and_stores_only_a_hash(store, app):
    install, created = register_install(event(app.headers), store, NOW)
    assert created and install.install_id == app.id
    assert install.secret_hash == secret_hash(app.secret) != app.secret
    install, created = register_install(event(app.headers), store, NOW)
    assert not created


def test_known_install_with_the_right_secret_passes(store, app):
    register_install(event(app.headers), store, NOW)
    assert require_install(event(app.headers), store, NOW).install_id == app.id


def test_unknown_install_is_refused_outside_register(store, app):
    assert status(lambda: require_install(event(app.headers), store, NOW)) == 401
    assert store.installs == {}


def test_wrong_secret_is_refused_also_on_register(store, app):
    register_install(event(app.headers), store, NOW)
    thief = App()
    thief.install_id = app.install_id
    assert status(lambda: require_install(event(thief.headers), store, NOW)) == 401
    assert status(lambda: register_install(event(thief.headers), store, NOW)) == 401
    assert store.install(app.id).secret_hash == secret_hash(app.secret)


@pytest.mark.parametrize("headers", [
    {},
    {"X-Install-Id": "not-a-uuid", "Authorization": "Bearer " + "a" * 43},
    {"X-Install-Id": "6f1c1f9e-1111-4c1d-9a5e-000000000000"},
    {"X-Install-Id": "6f1c1f9e-1111-4c1d-9a5e-000000000000", "Authorization": "Bearer short"},
    {"X-Install-Id": "6f1c1f9e-1111-4c1d-9a5e-000000000000", "Authorization": "Basic " + "a" * 43},
])
def test_malformed_credentials_are_refused(store, headers):
    assert status(lambda: register_install(event(headers), store, NOW)) == 401
    assert store.installs == {}


def test_install_id_is_case_insensitive(store, app):
    register_install(event(app.headers), store, NOW)
    lower = {**app.headers, "X-Install-Id": app.id}
    assert require_install(event(lower), store, NOW).install_id == app.id


def test_each_request_counts_as_activity(store, app):
    register_install(event(app.headers), store, NOW)
    require_install(event(app.headers), store, NOW + timedelta(days=3))
    assert store.last_seen[app.id] == NOW + timedelta(days=3)


def test_per_install_limit(store, app, monkeypatch):
    monkeypatch.setattr(ratelimit, "PER_INSTALL", 3)
    register_install(event(app.headers), store, NOW)  # 1
    require_install(event(app.headers), store, NOW)  # 2
    require_install(event(app.headers), store, NOW)  # 3
    assert status(lambda: require_install(event(app.headers), store, NOW)) == 429
    # Another install has its own budget; the next hour starts again.
    other = App()
    register_install(event(other.headers), store, NOW)
    require_install(event(app.headers), store, NOW + timedelta(hours=1))


def test_wrong_credentials_dont_use_up_the_budget(store, app, monkeypatch):
    monkeypatch.setattr(ratelimit, "PER_INSTALL", 2)
    register_install(event(app.headers), store, NOW)
    thief = App()
    thief.install_id = app.install_id
    for _ in range(5):
        status(lambda: require_install(event(thief.headers), store, NOW))
    require_install(event(app.headers), store, NOW)


def test_new_installs_are_capped_globally(store, monkeypatch):
    monkeypatch.setattr(ratelimit, "NEW_INSTALLS", 2)
    register_install(event(App().headers), store, NOW)
    register_install(event(App().headers), store, NOW)
    assert status(lambda: register_install(event(App().headers), store, NOW)) == 429
    assert len(store.installs) == 2


def test_window_start_is_the_whole_hour():
    assert ratelimit.window_start(NOW.replace(minute=59, second=59)) == NOW
