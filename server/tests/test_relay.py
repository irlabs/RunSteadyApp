import json
from datetime import UTC, datetime

import httpx
import pytest
from conftest import make_event
from ecdsa import NIST256p, SigningKey

from runsteady_server.api import handle
from runsteady_server.push_relay import handler
from runsteady_server.push_relay.apns import ApnsClient, ApnsConfig
from runsteady_server.push_relay.store import Device, MemoryStore

RUN_ID = "0F8E2C1A-3B4D-4E5F-8A9B-0C1D2E3F4A5B"  # as Swift's uuidString sends it
TOKEN = "ab" * 32
NOW = datetime(2026, 12, 13, 12, 0, 0, tzinfo=UTC)


class FakeApns:
    def __init__(self, status=200, reason=None):
        self.requests: list[httpx.Request] = []
        self.status, self.reason = status, reason

    def __call__(self, request):
        self.requests.append(request)
        if self.status != 200:
            return httpx.Response(self.status, json={"reason": self.reason})
        return httpx.Response(200, headers={"apns-id": request.headers["apns-id"]})


@pytest.fixture
def store(monkeypatch):
    store = MemoryStore()
    monkeypatch.setattr(handler, "get_store", lambda: store)
    monkeypatch.setattr(handler, "now", lambda: NOW)
    return store


@pytest.fixture
def fake_apns(monkeypatch):
    fake = FakeApns()
    key = SigningKey.generate(curve=NIST256p).to_pem(format="pkcs8").decode()
    config = ApnsConfig(key_id="K", team_id="T", topic="nl.irlabs.runsteady", key_pem=key)
    client = ApnsClient(config, transport=httpx.MockTransport(fake))
    monkeypatch.setattr(handler, "get_apns", lambda: client)
    return fake


def post(path, body):
    response = handle(make_event("POST", path, body), {})
    return response["statusCode"], json.loads(response["body"])


def run_ended(ended_at="2026-12-13T11:58:30Z", run_id=RUN_ID):
    return post("/run-ended", {"run_id": run_id, "ended_at": ended_at})


def test_register_stores_token_and_environment(allow_unauthenticated, store):
    status, _ = post("/register", {"device_token": TOKEN.upper(), "environment": "sandbox"})
    assert status == 200
    assert store.all() == [Device(TOKEN, "sandbox")]


def test_register_again_updates_the_environment(allow_unauthenticated, store):
    post("/register", {"device_token": TOKEN, "environment": "sandbox"})
    post("/register", {"device_token": TOKEN, "environment": "production"})
    assert store.all() == [Device(TOKEN, "production")]


@pytest.mark.parametrize("body", [
    {"device_token": "not-hex", "environment": "sandbox"},
    {"device_token": "ab", "environment": "sandbox"},
    {"device_token": TOKEN, "environment": "staging"},
    {"device_token": TOKEN},
])
def test_register_refuses_bad_input(allow_unauthenticated, store, body):
    assert post("/register", body)[0] == 400
    assert store.all() == []


def test_run_ended_reports_the_delay(allow_unauthenticated, store, fake_apns):
    status, body = run_ended()
    assert status == 200
    assert body["delay_s"] == 90.0
    assert body["pushes"] == []


def test_run_ended_pushes_to_each_device_with_the_run_id(allow_unauthenticated, store, fake_apns):
    store.save(Device(TOKEN, "sandbox"))
    store.save(Device("cd" * 32, "production"))
    status, body = run_ended()
    assert status == 200
    assert [p["status"] for p in body["pushes"]] == [200, 200]
    run_id = RUN_ID.lower()  # APNs wants a canonical (lowercase) UUID
    assert {r.headers["apns-id"] for r in fake_apns.requests} == {run_id}
    assert {r.url.host for r in fake_apns.requests} == {"api.sandbox.push.apple.com",
                                                        "api.push.apple.com"}
    payload = json.loads(fake_apns.requests[0].content)
    assert payload == {
        "aps": {"alert": {"title-loc-key": "checkin.prompt.title",
                          "loc-key": "checkin.prompt.body"}, "sound": "default"},
        "sessionID": run_id,
    }


def test_run_ended_returns_the_apns_error(allow_unauthenticated, store, fake_apns):
    store.save(Device(TOKEN, "sandbox"))
    fake_apns.status, fake_apns.reason = 400, "BadDeviceToken"
    _, body = run_ended()
    assert body["pushes"][0]["status"] == 400
    assert body["pushes"][0]["reason"] == "BadDeviceToken"


def test_run_ended_without_apns_config_still_logs_the_delay(allow_unauthenticated, store,
                                                            monkeypatch):
    store.save(Device(TOKEN, "sandbox"))
    monkeypatch.setattr(handler, "get_apns", lambda: None)
    status, body = run_ended()
    assert (status, body["devices"], body["pushes"]) == (200, 1, [])


@pytest.mark.parametrize("body", [
    {"run_id": "nope", "ended_at": "2026-12-13T11:58:30Z"},
    {"run_id": RUN_ID, "ended_at": "yesterday"},
    {"run_id": RUN_ID, "ended_at": "2026-12-13T11:58:30"},  # no time zone
    {"run_id": RUN_ID},
])
def test_run_ended_refuses_bad_input(allow_unauthenticated, store, fake_apns, body):
    assert post("/run-ended", body)[0] == 400
    assert fake_apns.requests == []


def test_relay_routes_need_a_caller(store):
    assert post("/register", {"device_token": TOKEN, "environment": "sandbox"})[0] == 401
    assert run_ended()[0] == 401
    assert store.all() == []


@pytest.mark.parametrize("status, reason, kept", [
    (410, "Unregistered", False),
    (410, "ExpiredToken", False),
    (400, "BadDeviceToken", True),  # likely a sandbox/production mismatch: keep it visible
    (400, "DeviceTokenNotForTopic", True),
    (429, "TooManyRequests", True),
    (500, "InternalServerError", True),
])
def test_only_a_410_drops_the_token(allow_unauthenticated, store, fake_apns, status, reason, kept):
    store.save(Device(TOKEN, "sandbox"))
    fake_apns.status, fake_apns.reason = status, reason
    run_ended()
    assert (store.all() == [Device(TOKEN, "sandbox")]) is kept
