"""APNs client: token-based auth (ES256 JWT), HTTP/2.

Pure Python on purpose (ecdsa, httpx + h2): no native wheels, so the deploy zip
doesn't depend on the libc of Scaleway's runtime.
https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns
"""

import base64
import json
import os
import time
from dataclasses import dataclass
from hashlib import sha256
from pathlib import Path

import httpx
from ecdsa import SigningKey
from ecdsa.util import sigencode_string

HOSTS = {
    "sandbox": "https://api.sandbox.push.apple.com",
    "production": "https://api.push.apple.com",
}
ENVIRONMENTS = frozenset(HOSTS)

# Apple: refresh the provider token no more than once every 20 minutes, and before 60.
TOKEN_LIFETIME = 40 * 60


@dataclass(frozen=True)
class ApnsConfig:
    key_id: str
    team_id: str
    topic: str
    key_pem: str

    @classmethod
    def from_env(cls) -> "ApnsConfig | None":
        """Deployed: APNS_KEY_P8 (base64 of the .p8). Local: APNS_KEY_PATH. None if incomplete."""
        key_id = os.environ.get("APNS_KEY_ID", "")
        team_id = os.environ.get("APNS_TEAM_ID", "")
        topic = os.environ.get("APNS_TOPIC", "")
        if b64 := os.environ.get("APNS_KEY_P8", ""):
            pem = base64.b64decode(b64).decode("ascii")
        elif path := os.environ.get("APNS_KEY_PATH", ""):
            pem = Path(path).expanduser().read_text()
        else:
            pem = ""
        if not (key_id and team_id and topic and pem):
            return None
        return cls(key_id=key_id, team_id=team_id, topic=topic, key_pem=pem)


def _b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


def provider_token(key_id: str, team_id: str, key: SigningKey, issued_at: int) -> str:
    """ES256 JWT: header {alg, kid}, claims {iss, iat}, signature raw r||s (JWS, RFC 7518)."""
    header = _b64url(json.dumps({"alg": "ES256", "kid": key_id}, separators=(",", ":")).encode())
    claims = _b64url(json.dumps({"iss": team_id, "iat": issued_at}, separators=(",", ":")).encode())
    signing_input = f"{header}.{claims}".encode("ascii")
    signature = key.sign_deterministic(signing_input, hashfunc=sha256, sigencode=sigencode_string)
    return f"{header}.{claims}.{_b64url(signature)}"


@dataclass(frozen=True)
class ApnsResult:
    status: int
    apns_id: str | None
    reason: str | None = None

    @property
    def ok(self) -> bool:
        return self.status == 200


class ApnsClient:
    def __init__(self, config: ApnsConfig, transport: httpx.BaseTransport | None = None,
                 clock=time.time) -> None:
        self.config = config
        self._key = SigningKey.from_pem(config.key_pem)
        self._clock = clock
        self._token: tuple[str, float] | None = None
        # One connection per host, kept between warm invocations (Apple prefers long-lived ones).
        self._http = httpx.Client(http2=True, timeout=10.0, transport=transport)

    def _bearer(self, *, fresh: bool = False) -> str:
        now = self._clock()
        if fresh or self._token is None or now - self._token[1] > TOKEN_LIFETIME:
            token = provider_token(self.config.key_id, self.config.team_id, self._key, int(now))
            self._token = (token, now)
        return self._token[0]

    def send_alert(self, device_token: str, environment: str, payload: dict, collapse_id: str,
                   apns_id: str | None = None) -> ApnsResult:
        """An alert push (priority 10: right away). `collapse_id` (at most 64 bytes) becomes the
        notification's identifier on the phone (K2, 2026-12-13), and a later push with the same one
        replaces it. `apns_id` (a lowercase UUID) only names the push in APNs' answer; without it
        APNs makes one up."""
        if environment not in ENVIRONMENTS:
            raise ValueError(f"unknown APNs environment {environment!r}")
        if len(collapse_id.encode()) > 64:
            raise ValueError("collapse id longer than 64 bytes")
        result = self._post(device_token, environment, payload, collapse_id, apns_id, fresh=False)
        if result.status == 403 and result.reason == "ExpiredProviderToken":
            result = self._post(device_token, environment, payload, collapse_id, apns_id, fresh=True)
        return result

    def _post(self, device_token: str, environment: str, payload: dict, collapse_id: str,
              apns_id: str | None, *, fresh: bool) -> ApnsResult:
        headers = {
            "authorization": f"bearer {self._bearer(fresh=fresh)}",
            "apns-topic": self.config.topic,
            "apns-push-type": "alert",
            "apns-priority": "10",
            "apns-collapse-id": collapse_id,
        }
        if apns_id:
            headers["apns-id"] = apns_id
        response = self._http.post(
            f"{HOSTS[environment]}/3/device/{device_token}",
            headers=headers,
            content=json.dumps(payload, separators=(",", ":")).encode(),
        )
        reason = None
        if response.status_code != 200:
            try:
                reason = response.json().get("reason")
            except ValueError:
                reason = response.text[:200] or None
        return ApnsResult(response.status_code, response.headers.get("apns-id"), reason)
