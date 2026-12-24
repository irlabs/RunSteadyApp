"""Who may call the backend. Deny by default.

K3b: every app install has an install id (UUID) and a random secret, made by the phone and kept
in its Keychain; the watch gets both from the phone. Each request sends

    X-Install-Id: <install id>
    Authorization: Bearer <secret>

`/register` creates an install the server doesn't know yet (trust on first use, under a global
limit on new installs); every other route needs a known install with the right secret. The
database keeps only sha256 of the secret: the secret is 256 random bits, not a password, so a slow
password hash would add nothing. Still to come: App Attest (A1), StoreKit entitlement (A2).

PX2: the coach has its own id and secret, so the server can't tell which install chats:

    X-Coach-Id: <coach id>
    Authorization: Bearer <coach secret>

Made at first launch, known from its first request on. A request with both ids is refused.
"""

import hmac
import re
import uuid
from dataclasses import dataclass
from datetime import datetime
from hashlib import sha256

from . import ratelimit
from .http import Event, HTTPError, header
from .store import Install, RelayStore

INSTALL_HEADER = "X-Install-Id"
COACH_HEADER = "X-Coach-Id"
# base64url or hex of at least 32 random bytes (the app sends 43 base64url characters).
_SECRET = re.compile(r"^[A-Za-z0-9_-]{43,128}$")


@dataclass(frozen=True)
class Credentials:
    install_id: str  # canonical lowercase UUID
    secret: str


def secret_hash(secret: str) -> str:
    return sha256(secret.encode("ascii")).hexdigest()


def _id_and_secret(event: Event, id_header: str) -> tuple[str, str]:
    scheme, _, secret = (header(event, "authorization") or "").partition(" ")
    secret = secret.strip()
    try:
        an_id = str(uuid.UUID(header(event, id_header) or ""))
    except ValueError as e:
        raise HTTPError(401, "unauthenticated") from e
    if scheme.lower() != "bearer" or not _SECRET.match(secret):
        raise HTTPError(401, "unauthenticated")
    return an_id, secret


def credentials(event: Event) -> Credentials:
    """The caller's install id and secret, or 401."""
    return Credentials(*_id_and_secret(event, INSTALL_HEADER))


def _verified(install: Install | None, creds: Credentials) -> Install:
    if install is None or not hmac.compare_digest(install.secret_hash, secret_hash(creds.secret)):
        raise HTTPError(401, "unauthenticated")
    return install


def require_install(event: Event, store: RelayStore, now: datetime) -> Install:
    """A known install with the right secret (else 401), within its rate limit (else 429)."""
    creds = credentials(event)
    install = _verified(store.install(creds.install_id), creds)
    ratelimit.per_install(store, install.install_id, now)
    store.touch(install.install_id, now)
    return install


def register_install(event: Event, store: RelayStore, now: datetime) -> tuple[Install, bool]:
    """Like `require_install`, but an unknown install id is created with this secret.
    Returns the install and whether it was new."""
    creds = credentials(event)
    created = False
    if store.install(creds.install_id) is None:
        ratelimit.new_install(store, now)
        created = store.create_install(creds.install_id, secret_hash(creds.secret), now)
    install = _verified(store.install(creds.install_id), creds)
    ratelimit.per_install(store, install.install_id, now)
    store.touch(install.install_id, now)
    return install, created


def require_coach(event: Event, store: RelayStore, now: datetime) -> str:
    """The caller's coach id. An unknown one is created with this secret; a known one with another
    secret is refused (401) and stays as it is. Whether it may use the coach: coach_proxy/limits.py.
    """
    coach_id, secret = _id_and_secret(event, COACH_HEADER)
    if header(event, INSTALL_HEADER) is not None:
        raise HTTPError(400, "a coach request must not name an install")
    known = store.coach_secret_hash(coach_id)
    if known is None:
        ratelimit.new_coach(store, now)
        store.create_coach(coach_id, secret_hash(secret), now)
        known = store.coach_secret_hash(coach_id)  # another request may have been first
    if known is None or not hmac.compare_digest(known, secret_hash(secret)):
        raise HTTPError(401, "unauthenticated")
    ratelimit.per_coach(store, coach_id, now)
    store.touch_coach(coach_id, now)
    return coach_id
