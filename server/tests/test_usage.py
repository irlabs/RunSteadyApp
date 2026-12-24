"""Usage counts (DA3): how often what happened, per hour and app version. No ids."""

from datetime import timedelta

import pytest
from conftest import App, call, make_event
from test_relay import (  # noqa: F401  (fixtures)
    NOW,
    RUN_ID,
    apns,
    clock,
    cron,
    received,
    register,
    run_ended,
)

from runsteady_server import ratelimit, usage
from runsteady_server.api import handle
from runsteady_server.push_relay import handler

PHONE, WATCH = "0.9+261222.181500", "0.9+261222.181501"
OTHER_RUN = "11111111-2222-4333-8444-555555555555"


class VersionedApp(App):
    def __init__(self, version: str | None) -> None:
        super().__init__()
        self.version = version

    @property
    def headers(self) -> dict:
        extra = {} if self.version is None else {"X-App-Version": self.version}
        return super().headers | extra


@pytest.fixture
def app():
    return VersionedApp(PHONE)


def counts(store) -> dict[tuple[str, str], int]:
    """(event, app version) → count, all hours together."""
    totals = {}
    for (_hour, version, event), n in store.usage.items():
        totals[event, version] = totals.get((event, version), 0) + n
    return totals


# --- The app version ----------------------------------------------------------------


@pytest.mark.parametrize("sent, stored", [
    ("0.8.9+261222.181500", "0.8.9+261222.181500"),
    ("1.0+1", "1.0+1"),
    (None, "unknown"),  # a build from before DA2
    ("", "unknown"),
    ("?+?", "unknown"),  # AppVersion without an Info.plist
    ("0.9", "unknown"),
    ("0.9+1; DROP TABLE runs", "unknown"),
    ("1." * 40 + "0+1", "unknown"),
])
def test_app_version(sent, stored):
    headers = {} if sent is None else {"x-app-version": sent}
    assert usage.app_version(make_event("POST", "/", headers=headers)) == stored


# --- Runs -------------------------------------------------------------------------------


def test_a_run_and_its_push_count_once_per_run(app, store, clock, apns):  # noqa: F811
    register(app)
    run_ended(app)
    run_ended(app)  # the watch sends it again
    received(app)
    assert counts(store) == {("run-ended", PHONE): 1, ("push-sent", PHONE): 1}


def test_a_run_only_the_phone_reports_counts_too(app, store, clock, apns):  # noqa: F811
    """A phone in reach confirms the run within seconds, and the watch then uploads nothing."""
    register(app)
    received(app)
    received(app)
    run_ended(app)  # a late one after all
    assert counts(store) == {("run-ended", PHONE): 1}


def test_counts_are_per_hour_and_version(app, store, clock, apns):  # noqa: F811
    register(app)
    received(app)
    app.version = "1.0+261230.090000"
    clock[0] = NOW + timedelta(minutes=70)
    received(app, OTHER_RUN)
    assert store.usage == {
        (NOW, PHONE, "run-ended"): 1,
        (NOW + timedelta(hours=1), "1.0+261230.090000", "run-ended"): 1,
    }


def test_a_refused_push_counts_as_failed(app, store, clock, apns):  # noqa: F811
    register(app)
    apns.status, apns.reason = 400, "BadDeviceToken"
    run_ended(app)
    assert counts(store) == {("run-ended", PHONE): 1, ("push-failed", PHONE): 1}


def test_apns_out_of_reach_counts_as_failed(app, store, clock, monkeypatch):  # noqa: F811
    class Broken:
        def send_alert(self, *_a, **_k):
            raise OSError("no route to APNs")

    register(app)
    monkeypatch.setattr(handler, "get_apns", lambda: Broken())
    with pytest.raises(OSError):
        run_ended(app)
    assert counts(store) == {("run-ended", PHONE): 1, ("push-failed", PHONE): 1,
                             ("server-error", PHONE): 1}


def test_no_push_no_push_count(app, store, clock, monkeypatch):  # noqa: F811
    register(app)
    monkeypatch.setattr(handler, "get_apns", lambda: None)
    run_ended(app)
    assert counts(store) == {("run-ended", PHONE): 1}


def test_a_reminder_counts_under_the_version_that_asked_for_it(app, store, clock, apns):  # noqa: F811
    register(app)
    app.version = WATCH
    run_ended(app)
    clock[0] = NOW + timedelta(hours=2)
    cron()
    cron()
    assert store.usage[clock[0], WATCH, "reminder-sent"] == 1
    assert counts(store)["reminder-sent", WATCH] == 1


def test_a_refused_reminder_counts_as_failed(app, store, clock, apns):  # noqa: F811
    register(app)
    run_ended(app)
    clock[0] = NOW + timedelta(hours=2)
    apns.status = 400
    cron()
    assert counts(store)["reminder-failed", PHONE] == 1


# --- Limits and errors -----------------------------------------------------------------------


def test_a_limit_counts_once_an_hour(app, store, clock, apns, monkeypatch):  # noqa: F811
    """Not once per refused request: a runaway client would drown everything else."""
    monkeypatch.setattr(ratelimit, "PER_INSTALL", 1)
    register(app)
    assert [received(app)[0] for _ in range(3)] == [429, 429, 429]
    assert counts(store) == {("limit-reached", PHONE): 1}
    clock[0] = NOW + timedelta(hours=1)
    received(app)
    received(app)
    assert counts(store)["limit-reached", PHONE] == 2


def test_other_services_count_limits_too(app, coach, store, monkeypatch):
    monkeypatch.setattr(ratelimit, "PER_INSTALL", 1)
    register(app)
    assert handle(make_event("DELETE", "/reports", {}, app.headers), {})["statusCode"] == 429
    assert counts(store) == {("limit-reached", PHONE): 1}
    monkeypatch.setattr(ratelimit, "PER_COACH", 0)
    event = make_event("GET", "/coach/status", None, coach.headers | {"X-App-Version": PHONE})
    assert handle(event, {})["statusCode"] == 429
    assert counts(store) == {("limit-reached", PHONE): 2}


def test_a_5xx_answer_is_a_server_error(app, store, clock, monkeypatch):  # noqa: F811
    for name in ("REPORTS_BUCKET", "REPORTS_DIR"):
        monkeypatch.delenv(name, raising=False)
    register(app)
    headers = app.headers | {"X-Reporter-Id": OTHER_RUN}
    assert handle(make_event("DELETE", "/reports", {}, headers), {})["statusCode"] == 503
    assert counts(store) == {("server-error", PHONE): 1}


def test_client_mistakes_are_not_server_errors(app, store, clock):  # noqa: F811
    register(app)
    assert call("/run-received", {"run_id": "nope"}, app.headers)[0] == 400
    assert received(App())[0] == 401
    assert store.usage == {}


def test_a_crash_in_the_cron_is_a_server_error(app, store, clock, apns, monkeypatch):  # noqa: F811
    def broken(_now):
        raise RuntimeError("bug")

    monkeypatch.setattr(store, "purge", broken)
    with pytest.raises(RuntimeError):
        cron()
    assert counts(store) == {("server-error", "unknown"): 1}


def test_a_failed_count_changes_nothing_for_the_app(app, store, clock, apns, monkeypatch,  # noqa: F811
                                                    capsys):
    def broken(*_a):
        raise OSError("table missing")

    monkeypatch.setattr(store, "count", broken)
    register(app)
    assert run_ended(app)[1]["pushed"] is True
    assert "usage event=push-sent error=OSError" in capsys.readouterr().out


def test_no_count_without_an_open_database(app, store, clock, monkeypatch):  # noqa: F811
    """Couldn't connect: trying again for the count would only add another timeout."""
    def broken(_id):
        raise OSError("connection timed out")

    monkeypatch.setattr(store, "install", broken)
    monkeypatch.setattr(type(store), "is_open", False)
    with pytest.raises(OSError):
        received(app)
    assert store.usage == {}
