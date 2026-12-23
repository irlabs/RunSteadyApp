import base64
import json

import httpx
import pytest
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import encode_dss_signature

from runsteady_server.push_relay.apns import ApnsClient, ApnsConfig, provider_token

RUN_ID = "0f8e2c1a-3b4d-4e5f-8a9b-0c1d2e3f4a5b"
DEVICE = "ab" * 32
OLD_TOKEN = ("eyJhbGciOiJFUzI1NiIsImtpZCI6IktFWTEyMyJ9.eyJpc3MiOiJURUFNNDU2IiwiaWF0IjoxNzAwMDAwMDAwfQ"
             ".dTaSXamU7bzy7mH8UBzyTV0IzsgW9ENX30Owg_1qYq9k431qtimH2Mu3La0pGu24LucWc6Nuq9STv_sdmtW1DA")


def b64url_decode(part: str) -> bytes:
    return base64.urlsafe_b64decode(part + "=" * (-len(part) % 4))


@pytest.fixture
def config(apns_key_pem):
    return ApnsConfig(key_id="KEY123", team_id="TEAM456", topic="nl.irlabs.runsteady",
                      key_pem=apns_key_pem)


class FakeApns:
    """Answers like APNs; the replies list is consumed in order, then 200."""

    def __init__(self, replies=()):
        self.requests: list[httpx.Request] = []
        self.replies = list(replies)

    def __call__(self, request: httpx.Request) -> httpx.Response:
        self.requests.append(request)
        if self.replies:
            status, reason = self.replies.pop(0)
            return httpx.Response(status, json={"reason": reason})
        return httpx.Response(200, headers={"apns-id": request.headers.get("apns-id", "made-by-apns")})


def client(config, fake, clock=lambda: 1_700_000_000):
    return ApnsClient(config, transport=httpx.MockTransport(fake), clock=clock)


def test_provider_token_is_a_valid_es256_jwt(apns_key):
    token = provider_token("KEY123", "TEAM456", apns_key, 1_700_000_000)
    header, claims, signature = token.split(".")
    assert json.loads(b64url_decode(header)) == {"alg": "ES256", "kid": "KEY123"}
    assert json.loads(b64url_decode(claims)) == {"iss": "TEAM456", "iat": 1_700_000_000}
    raw = b64url_decode(signature)
    assert len(raw) == 64  # r||s, not DER
    der = encode_dss_signature(int.from_bytes(raw[:32]), int.from_bytes(raw[32:]))
    apns_key.public_key().verify(der, f"{header}.{claims}".encode(), ec.ECDSA(hashes.SHA256()))


def test_the_signature_is_always_64_bytes_and_deterministic():
    """r or s with leading zeros is shorter in DER: 1 in 128 tokens. The nonce comes from the key and
    the message (RFC 6979), so the same token gets the same signature.
    The key is the P-256 example in RFC 6979, A.2.5."""
    key = ec.derive_private_key(
        0xC9AFA9D845BA75166B5C215767B1D6934E50C3DB36E89B127B8A622B120F6721, ec.SECP256R1())
    raws = []
    for issued_at in range(1_700_000_000, 1_700_001_000):
        token = provider_token("KEY123", "TEAM456", key, issued_at)
        assert token == provider_token("KEY123", "TEAM456", key, issued_at)
        raws.append(b64url_decode(token.split(".")[2]))
    assert {len(raw) for raw in raws} == {64}
    assert any(raw[0] == 0 or raw[32] == 0 for raw in raws)  # the padding was needed
    # The same as the `ecdsa` library made until K3i.
    assert provider_token("KEY123", "TEAM456", key, 1_700_000_000) == OLD_TOKEN


def test_alert_request(config):
    fake = FakeApns()
    result = client(config, fake).send_alert(DEVICE, "sandbox", {"aps": {}}, RUN_ID, apns_id=RUN_ID)
    assert result.ok and result.apns_id == RUN_ID
    (request,) = fake.requests
    assert str(request.url) == f"https://api.sandbox.push.apple.com/3/device/{DEVICE}"
    assert request.headers["apns-id"] == RUN_ID
    assert request.headers["apns-collapse-id"] == RUN_ID
    assert request.headers["apns-push-type"] == "alert"
    assert request.headers["apns-priority"] == "10"
    assert request.headers["apns-topic"] == "nl.irlabs.runsteady"
    assert request.headers["authorization"].startswith("bearer ")
    assert json.loads(request.content) == {"aps": {}}


def test_without_apns_id_only_the_collapse_id_is_sent(config):
    fake = FakeApns()
    client(config, fake).send_alert(DEVICE, "sandbox", {}, f"reminder-{RUN_ID}")
    (request,) = fake.requests
    assert "apns-id" not in request.headers
    assert request.headers["apns-collapse-id"] == f"reminder-{RUN_ID}"


def test_collapse_id_over_64_bytes_is_refused(config):
    with pytest.raises(ValueError):
        client(config, FakeApns()).send_alert(DEVICE, "sandbox", {}, "x" * 65)


def test_production_host(config):
    fake = FakeApns()
    client(config, fake).send_alert(DEVICE, "production", {}, RUN_ID)
    assert fake.requests[0].url.host == "api.push.apple.com"


def test_unknown_environment_is_refused(config):
    with pytest.raises(ValueError):
        client(config, FakeApns()).send_alert(DEVICE, "staging", {}, RUN_ID)


def test_error_reason_is_returned(config):
    fake = FakeApns(replies=[(400, "BadDeviceToken")])
    result = client(config, fake).send_alert(DEVICE, "sandbox", {}, RUN_ID)
    assert (result.status, result.reason, result.ok) == (400, "BadDeviceToken", False)


def test_provider_token_is_reused_then_refreshed(config):
    now = [1_700_000_000]
    fake = FakeApns()
    apns = client(config, fake, clock=lambda: now[0])
    apns.send_alert(DEVICE, "sandbox", {}, RUN_ID)
    now[0] += 30 * 60
    apns.send_alert(DEVICE, "sandbox", {}, RUN_ID)
    now[0] += 15 * 60
    apns.send_alert(DEVICE, "sandbox", {}, RUN_ID)
    tokens = [r.headers["authorization"] for r in fake.requests]
    assert tokens[0] == tokens[1] != tokens[2]


def test_expired_provider_token_is_retried_once_with_a_fresh_one(config):
    now = [1_700_000_000]
    fake = FakeApns(replies=[(403, "ExpiredProviderToken")])
    apns = client(config, fake, clock=lambda: now[0])
    apns._bearer()  # an older token in the cache
    now[0] += 60
    assert apns.send_alert(DEVICE, "sandbox", {}, RUN_ID).ok
    first, second = (r.headers["authorization"] for r in fake.requests)
    assert first != second


def test_config_from_env_reads_base64_key(monkeypatch, apns_key_pem):
    monkeypatch.setenv("APNS_KEY_ID", "K")
    monkeypatch.setenv("APNS_TEAM_ID", "T")
    monkeypatch.setenv("APNS_TOPIC", "nl.irlabs.runsteady")
    monkeypatch.setenv("APNS_KEY_P8", base64.b64encode(apns_key_pem.encode()).decode())
    assert ApnsConfig.from_env().key_pem == apns_key_pem


def test_config_from_env_is_none_when_incomplete(monkeypatch):
    for name in ("APNS_KEY_ID", "APNS_TEAM_ID", "APNS_TOPIC", "APNS_KEY_P8", "APNS_KEY_PATH"):
        monkeypatch.delenv(name, raising=False)
    assert ApnsConfig.from_env() is None
