"""Who may call the backend. Deny by default.

Planned (LAUNCH.md): install id + install secret (K3), App Attest (A1),
StoreKit entitlement check (A2). Until then:
- K2 spike: `Authorization: Bearer <RUNSTEADY_SPIKE_TOKEN>`, never in prod
  (RUNSTEADY_ENV=prod ignores the token). Removed in K3b.
- RUNSTEADY_ALLOW_UNAUTHENTICATED=1: local development only, never set it in
  a deployed namespace.
"""

import hmac
import os

from .http import Event, HTTPError, header


def _spike_token_ok(event: Event) -> bool:
    expected = os.environ.get("RUNSTEADY_SPIKE_TOKEN", "")
    if not expected or os.environ.get("RUNSTEADY_ENV") == "prod":
        return False
    given = header(event, "authorization") or ""
    scheme, _, token = given.partition(" ")
    return scheme.lower() == "bearer" and hmac.compare_digest(token.strip(), expected)


def require_caller(event: Event) -> None:
    """Raise HTTPError(401) unless the request comes from a real app install."""
    if os.environ.get("RUNSTEADY_ALLOW_UNAUTHENTICATED") == "1":
        return
    if _spike_token_ok(event):
        return
    # TODO(K3/A1): verify install id + secret, then App Attest assertion.
    raise HTTPError(401, "unauthenticated")
