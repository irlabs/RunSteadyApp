"""Who may call the backend. Deny by default.

Planned (LAUNCH.md): install id + install secret (K3), App Attest (A1),
StoreKit entitlement check (A2). None of it exists yet, so every request is
refused unless RUNSTEADY_ALLOW_UNAUTHENTICATED=1 (local development only,
never set it in a deployed namespace).
"""

import os

from .http import Event, HTTPError


def require_caller(event: Event) -> None:
    """Raise HTTPError(401) unless the request comes from a real app install."""
    if os.environ.get("RUNSTEADY_ALLOW_UNAUTHENTICATED") == "1":
        return
    # TODO(K3/A1): verify install id + secret, then App Attest assertion.
    raise HTTPError(401, "unauthenticated")
