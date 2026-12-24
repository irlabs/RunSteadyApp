import json
from datetime import UTC, datetime, timedelta

import httpx
import pytest
from conftest import App, break_cryptography, call

from runsteady_server import ratelimit
from runsteady_server.api import handle_cron
from runsteady_server.push_relay import handler
from runsteady_server.push_relay.apns import ApnsClient, ApnsConfig

RUN_ID = "0F8E2C1A-3B4D-4E5F-8A9B-0C1D2E3F4A5B"  # as Swift's uuidString sends it
RUN = RUN_ID.lower()  # APNs wants a canonical (lowercase) UUID
TOKEN = "ab" * 32
NOW = datetime(2026, 12, 13, 12, 0, 0, tzinfo=UTC)
ENDED = "2026-12-13T11:58:30Z"
REMIND = "2026-12-13T13:58:30Z"


class FakeApns:
    def __init__(self, status=200, reason=None):
        self.requests: list[httpx.Request] = []
        self.status, self.reason = status, reason

    def __call__(self, request):
        self.requests.append(request)
        if self.status != 200:
            return httpx.Response(self.status, json={"reason": self.reason})
        return httpx.Response(200, headers={"apns-id": request.headers.get("apns-id", "x")})


@pytest.fixture
def clock(monkeypatch):
    now = [NOW]
    monkeypatch.setattr(handler, "now", lambda: now[0])
    return now


@pytest.fixture
def apns(monkeypatch, clock, apns_key_pem):
    fake = FakeApns()
    config = ApnsConfig(key_id="K", team_id="T", topic="nl.irlabs.runsteady", key_pem=apns_key_pem)
    client = ApnsClient(config, transport=httpx.MockTransport(fake))
    monkeypatch.setattr(handler, "get_apns", lambda: client)
    return fake


def register(app, token=TOKEN, environment="sandbox"):
    return call("/register", {"device_token": token, "environment": environment}, app.headers)


def run_ended(app, run_id=RUN_ID, ended_at=ENDED, remind_at=REMIND):
    body = {"run_id": run_id, "ended_at": ended_at}
    if remind_at is not None:
        body["remind_at"] = remind_at
    return call("/run-ended", body, app.headers)


def received(app, run_id=RUN_ID):
    return call("/run-received", {"run_id": run_id}, app.headers)


def payload(request):
    return json.loads(request.content)


# --- /register ---------------------------------------------------------------


def test_register_stores_token_and_environment(app, store, clock):
    status, body = register(app, TOKEN.upper())
    assert (status, body["new"]) == (200, True)
    install = store.install(app.id)
    assert (install.device_token, install.environment) == (TOKEN, "sandbox")
    status, body = register(app, "cd" * 32, "production")
    assert (status, body["new"]) == (200, False)
    install = store.install(app.id)
    assert (install.device_token, install.environment) == ("cd" * 32, "production")


def test_a_token_belongs_to_one_install(app, store, clock):
    """The app reinstalled: a new install, the same phone. Only the newest gets the pushes."""
    register(app)
    again = App()
    register(again)
    assert store.install(app.id).device_token is None
    assert store.install(again.id).device_token == TOKEN


@pytest.mark.parametrize("body", [
    {"device_token": "not-hex", "environment": "sandbox"},
    {"device_token": "ab", "environment": "sandbox"},
    {"device_token": TOKEN, "environment": "staging"},
    {"device_token": TOKEN},
])
def test_register_refuses_bad_input(app, store, clock, body):
    assert call("/register", body, app.headers)[0] == 400
    assert store.install(app.id).device_token is None


def test_routes_need_credentials(store, clock, apns):
    assert call("/register", {"device_token": TOKEN, "environment": "sandbox"})[0] == 401
    assert run_ended(App())[0] == 401  # unknown install
    assert received(App())[0] == 401
    assert store.installs == {} and store.runs == {}
    assert apns.requests == []


# --- /run-ended ----------------------------------------------------------------


def test_run_ended_pushes_with_the_run_id(app, store, clock, apns):
    register(app)
    status, body = run_ended(app)
    assert status == 200
    assert body == {"delay_s": 90.0, "pushed": True, "push_status": 200, "reminder": REMIND[:-1]
                    + "+00:00"}
    (request,) = apns.requests
    assert request.headers["apns-id"] == RUN
    assert request.headers["apns-collapse-id"] == RUN
    assert request.url.host == "api.sandbox.push.apple.com"
    assert payload(request) == {
        "aps": {"alert": {"title-loc-key": "checkin.prompt.title",
                          "loc-key": "checkin.prompt.body"}, "sound": "default"},
        "sessionID": RUN,
    }


def test_production_install_goes_to_the_production_host(app, store, clock, apns):
    register(app, environment="production")
    run_ended(app)
    assert apns.requests[0].url.host == "api.push.apple.com"


def test_a_repeated_upload_pushes_once(app, store, clock, apns):
    register(app)
    run_ended(app)
    status, body = run_ended(app)
    assert (status, body["pushed"]) == (200, False)
    assert len(apns.requests) == 1


def test_no_push_when_the_phone_already_has_the_run(app, store, clock, apns):
    register(app)
    received(app)
    status, body = run_ended(app)
    assert (status, body["pushed"], body["reminder"]) == (200, False, None)
    assert apns.requests == []


def test_another_install_cant_claim_a_run(app, store, clock, apns):
    register(app)
    run_ended(app)
    other = App()
    register(other, "cd" * 32)
    received(other)  # doesn't cancel app's reminder
    assert run_ended(other)[1]["pushed"] is False
    assert store.runs[RUN].install_id == app.id and store.runs[RUN].received_at is None


def test_run_ended_without_a_device_token(app, store, clock, apns):
    call("/register", {}, app.headers)  # 400, but the install exists
    status, body = run_ended(app)
    assert (status, body["pushed"]) == (200, False)
    assert apns.requests == []


def test_run_ended_without_apns_config(app, store, clock, monkeypatch):
    register(app)
    monkeypatch.setattr(handler, "get_apns", lambda: None)
    assert run_ended(app)[1]["pushed"] is False


def test_late_upload_gets_no_reminder(app, store, clock, apns):
    register(app)
    clock[0] = NOW + timedelta(hours=3)
    status, body = run_ended(app)
    assert (status, body["pushed"], body["reminder"]) == (200, True, None)
    assert store.runs[RUN].remind_at is None


def test_without_remind_at_there_is_no_reminder(app, store, clock, apns):
    register(app)
    assert run_ended(app, remind_at=None)[1]["reminder"] is None


@pytest.mark.parametrize("body", [
    {"run_id": "nope", "ended_at": ENDED},
    {"run_id": RUN_ID, "ended_at": "yesterday"},
    {"run_id": RUN_ID, "ended_at": "2026-12-13T11:58:30"},  # no time zone
    {"run_id": RUN_ID},
    {"run_id": RUN_ID, "ended_at": ENDED, "remind_at": "2026-12-13T11:00:00Z"},  # before the end
    {"run_id": RUN_ID, "ended_at": ENDED, "remind_at": "2026-12-15T08:00:00Z"},  # days later
])
def test_run_ended_refuses_bad_input(app, store, clock, apns, body):
    register(app)
    assert call("/run-ended", body, app.headers)[0] == 400
    assert apns.requests == [] and store.runs == {}


def test_run_pushes_are_capped_globally(app, store, clock, apns, monkeypatch):
    monkeypatch.setattr(ratelimit, "RUN_PUSHES", 1)
    register(app)
    run_ended(app)
    assert run_ended(app, run_id="11111111-2222-4333-8444-555555555555")[0] == 429


@pytest.mark.parametrize("status, reason, kept", [
    (410, "Unregistered", False),
    (410, "ExpiredToken", False),
    (400, "BadDeviceToken", True),  # likely a sandbox/production mismatch: keep it visible
    (400, "DeviceTokenNotForTopic", True),
    (429, "TooManyRequests", True),
    (500, "InternalServerError", True),
])
def test_only_a_410_drops_the_token(app, store, clock, apns, status, reason, kept):
    register(app)
    apns.status, apns.reason = status, reason
    run_ended(app)
    assert (store.install(app.id).device_token == TOKEN) is kept


# --- CRON: reminders and purge --------------------------------------------------


def cron():
    response = handle_cron({}, {})
    assert response["statusCode"] == 200
    return json.loads(response["body"])


def test_reminder_is_sent_once_when_due(app, store, clock, apns):
    register(app)
    run_ended(app)
    clock[0] = NOW + timedelta(hours=1, minutes=50)
    assert cron()["sent"] == 0
    clock[0] = NOW + timedelta(hours=2)
    assert cron()["sent"] == 1
    assert cron()["sent"] == 0
    _first, reminder = apns.requests
    assert reminder.headers["apns-collapse-id"] == f"reminder-{RUN}"
    assert "apns-id" not in reminder.headers  # the run id is the first push's
    assert payload(reminder)["aps"]["alert"] == {"title-loc-key": "checkin.reminder.title",
                                                 "loc-key": "checkin.reminder.body"}
    assert payload(reminder)["sessionID"] == RUN


def test_received_run_drops_the_reminder(app, store, clock, apns):
    register(app)
    run_ended(app)
    received(app)
    clock[0] = NOW + timedelta(hours=3)
    assert cron()["sent"] == 0
    assert len(apns.requests) == 1


def test_reminder_retried_when_apns_says_later(app, store, clock, apns):
    register(app)
    run_ended(app)
    clock[0] = NOW + timedelta(hours=3)
    apns.status, apns.reason = 503, "ServiceUnavailable"
    assert cron()["sent"] == 0
    apns.status = 200
    assert cron()["sent"] == 1


def test_reminder_not_retried_after_a_permanent_error(app, store, clock, apns):
    register(app)
    run_ended(app)
    clock[0] = NOW + timedelta(hours=3)
    apns.status, apns.reason = 400, "BadDeviceToken"
    cron()
    apns.status = 200
    assert cron()["sent"] == 0


def test_purge_after_a_day_and_idle_installs_after_90_days(app, store, clock, apns):
    register(app)
    run_ended(app)
    clock[0] = NOW + timedelta(hours=23)
    assert cron()["purged"]["runs"] == 0
    clock[0] = NOW + timedelta(hours=25)
    # three counters: new installs, this install, run pushes
    assert cron()["purged"] == {"runs": 1, "installs": 0, "rate_limits": 3,
                                "usage_counts": 0, "coach_calls": 0, "coach_installs": 0}
    clock[0] = NOW + timedelta(days=91)
    assert cron()["purged"]["installs"] == 1
    assert store.installs == {}


def test_cron_without_anything_to_do():
    assert handle_cron({}, {})["statusCode"] == 200


# --- Due markers: the CRON skips the database when nothing is due -----------------------------


@pytest.fixture
def markers(monkeypatch):
    from runsteady_server.push_relay import due

    fake = due.MemoryMarkers()
    monkeypatch.setattr(handler, "get_markers", lambda: fake)
    return fake


def test_run_ended_marks_reminder_and_purge(app, store, clock, apns, markers):
    register(app)
    run_ended(app)
    # purge: the hour after NOW + 24 h; NOW is 12:00 sharp, so 13:00 the next day
    assert markers.keys == {f"due/20261213T135830Z_{RUN}", "due/20261214T130000Z_purge"}


def test_run_received_drops_the_reminder_marker(app, store, clock, apns, markers):
    register(app)
    run_ended(app)
    received(app)
    assert markers.keys == {"due/20261214T130000Z_purge"}


def test_cron_leaves_the_database_alone_until_a_marker_is_due(app, store, clock, apns, markers):
    register(app)
    run_ended(app)
    clock[0] = NOW + timedelta(hours=1)
    assert cron() == {"sent": 0, "purged": {}, "database": False}
    clock[0] = NOW + timedelta(hours=2)
    assert cron()["sent"] == 1
    assert markers.keys == {"due/20261214T130000Z_purge"}  # the reminder's is cleared
    assert cron()["database"] is False
    clock[0] = datetime(2026, 12, 14, 13, 0, 5, tzinfo=UTC)
    assert cron()["purged"]["runs"] == 1
    assert markers.keys == set()


def test_reminder_retry_gets_a_new_marker(app, store, clock, apns, markers):
    register(app)
    run_ended(app)
    clock[0] = NOW + timedelta(hours=2)
    apns.status, apns.reason = 503, "ServiceUnavailable"
    assert cron()["sent"] == 0
    assert f"due/20261213T140500Z_{RUN}" in markers.keys
    apns.status = 200
    clock[0] = NOW + timedelta(hours=2, minutes=5)
    assert cron()["sent"] == 1


def test_daily_tick_opens_the_database(markers, clock):
    clock[0] = datetime(2026, 12, 14, handler.DAILY_HOUR, 0, 3, tzinfo=UTC)
    assert cron()["database"] is True
    clock[0] = datetime(2026, 12, 14, handler.DAILY_HOUR, 5, 3, tzinfo=UTC)
    assert cron()["database"] is False


def test_a_failed_listing_asks_the_policy(markers, clock, monkeypatch):
    def broken(_prefix):
        raise OSError("Object Storage down")

    monkeypatch.setattr(markers, "list_keys", broken)
    clock[0] = NOW + timedelta(minutes=7)
    assert cron()["database"] is False  # the policy: skip, the markers wait for the next tick
    monkeypatch.setattr(handler, "wake_without_markers", lambda _e: True)
    assert cron()["database"] is True
    monkeypatch.setattr(handler, "wake_without_markers", lambda _e: False)
    assert cron()["database"] is False


def test_a_failed_marker_write_still_pushes(app, store, clock, apns, markers, monkeypatch):
    def broken(_key):
        raise OSError("Object Storage down")

    monkeypatch.setattr(markers, "put", broken)
    register(app)
    assert run_ended(app)[1]["pushed"] is True


def test_a_run_survives_a_push_that_cant_be_signed(app, store, clock, apns, markers, monkeypatch):
    """`cryptography` doesn't load: no push, but the reminder goes out once a good build is there."""
    register(app)
    with monkeypatch.context() as broken:
        break_cryptography(broken)
        with pytest.raises(ImportError):
            run_ended(app)
    assert apns.requests == []
    assert RUN in store.runs and any(RUN in key for key in markers.keys)
    assert [event for _hour, _version, event in store.usage] == [
        "run-ended", "push-failed", "server-error"]
    clock[0] = NOW + timedelta(hours=2)
    assert cron()["sent"] == 1


# --- timing (cold calls ran into the 30 s gateway timeout, 2026-12-17) --------


def timing_lines(out):
    return [line for line in out.splitlines() if line.startswith("timing ")]


def test_each_request_logs_its_time_and_whether_the_instance_was_cold(app, clock, capsys,
                                                                      monkeypatch):
    monkeypatch.setattr(handler, "_warm", False)  # as after a cold start
    register(app)
    received(app)
    first, second = timing_lines(capsys.readouterr().out)
    assert first.startswith("timing route=/register cold=yes ms=")
    assert second.startswith("timing route=/run-received cold=no ms=")
    assert "db_connect_ms=-" in second  # the memory store has no connection to open


def test_timing_is_logged_when_the_route_fails(app, clock, capsys):
    status, _ = call("/run-received", {"run_id": RUN_ID}, {"X-Install-Id": app.install_id})
    assert status == 401
    assert timing_lines(capsys.readouterr().out)[0].startswith("timing route=/run-received ")


# --- Crashes: the runtime answers 500 and logs nothing itself (CRON, 2026-12-23) --------------


class NoDatabase:
    """As a Serverless SQL that doesn't wake in time."""

    is_open = False
    connect_ms = None

    def __getattr__(self, _name):
        def query(*_a, **_k):
            try:
                raise TimeoutError("timed out")
            except TimeoutError as e:
                raise RuntimeError("no connection to host secret-host") from e
        return query

    def close(self):
        pass


def error_lines(out):
    return [line for line in out.splitlines() if line.startswith("error ")]


def test_a_crashed_request_is_logged(app, clock, capsys, monkeypatch):
    monkeypatch.setattr(handler, "get_store", NoDatabase)
    with pytest.raises(RuntimeError):
        run_ended(app)
    (line,) = error_lines(capsys.readouterr().out)
    assert line.startswith("error route=/run-ended type=RuntimeError cause=TimeoutError at=auth.py:")
    assert "secret-host" not in line  # a message can hold ids or addresses


def test_a_crashed_cron_tick_is_logged(clock, capsys, monkeypatch):
    monkeypatch.setattr(handler, "get_store", NoDatabase)
    with pytest.raises(RuntimeError):
        handle_cron({}, {})
    (line,) = error_lines(capsys.readouterr().out)
    assert line.startswith("error route=cron type=RuntimeError cause=TimeoutError at=handler.py:")


def test_a_refused_request_is_no_error(app, clock, capsys):
    assert received(app)[0] == 401
    assert error_lines(capsys.readouterr().out) == []
