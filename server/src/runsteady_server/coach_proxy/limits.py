"""Who may use the coach, and how much (PX2, PX4). Checked before every call, from `coach_calls`.

The defaults are here; `scripts/coach-settings` changes them without a deploy (table coach_settings).
A day is a UTC day. Calls that run at the same moment don't see each other's cost yet, so a day can end a
few cents over the limit.

A runner over a limit gets the check-in without AI, not an error: `reason` tells the app why.
"""

from dataclasses import dataclass, fields, replace
from datetime import datetime
from decimal import Decimal, InvalidOperation

from ..http import HTTPError
from ..store import RelayStore

# What the app gets to see. Know every one of them there too: RunSteadyKit `CoachUnavailable`.
NOT_ALLOWED = "not_allowed"  # not on the allowlist
OFF = "off"  # the off switch, or no model key on the server
DAILY_LIMIT = "daily_limit"  # everyone together
RUNNER_LIMIT = "runner_limit"  # this coach id today
CHECK_IN_LIMIT = "check_in_limit"  # chat messages in this check-in
TOO_LONG = "too_long"
MODEL_FAILED = "model_failed"


class Refused(HTTPError):
    """Not a server error: the limits do their work."""

    def __init__(self, status: int, reason: str) -> None:
        super().__init__(status, "coach not available", reason)


@dataclass(frozen=True)
class Settings:
    enabled: bool = True
    daily_usd: Decimal = Decimal("1.00")
    calls_per_day: int = 60  # per coach id: about 25 chat messages
    messages_per_check_in: int = 20  # chat messages, each one reply
    message_chars: int = 1000  # one message from the runner


KEYS = tuple(f.name for f in fields(Settings))
# Everything the app sends in one call: facts, notes and the whole chat. A normal one is under 8000.
TOTAL_CHARS = 40_000


def parse(key: str, value: str) -> bool | Decimal | int:
    """The value of a setting, or ValueError."""
    if key == "enabled":
        if value not in ("on", "off"):
            raise ValueError("enabled must be on or off")
        return value == "on"
    if key == "daily_usd":
        try:
            amount = Decimal(value)
        except InvalidOperation as e:
            raise ValueError("daily_usd must be an amount, like 1.50") from e
        if not (amount.is_finite() and 0 <= amount <= 100):
            raise ValueError("daily_usd must be 0 to 100")
        return amount
    if key in KEYS:
        if not (value.isascii() and value.isdigit()):
            raise ValueError(f"{key} must be a whole number")
        return int(value)
    raise ValueError(f"no setting {key}; there are {', '.join(KEYS)}")


def settings(store: RelayStore) -> Settings:
    """The defaults with the saved changes. A value nobody can read turns the coach off: guessing a
    limit could cost money."""
    try:
        return replace(Settings(), **{k: parse(k, v) for k, v in store.coach_settings().items()})
    except ValueError as e:
        print("coach-settings", f"error={e}", flush=True)
        return Settings(enabled=False)


def check(store: RelayStore, coach_id: str, now: datetime, *, has_model: bool,
          check_in_id: str | None = None, replying: bool = False) -> Settings:
    """Raises `Refused` when this coach id can't have a call now."""
    if not store.is_coach_allowed(coach_id):
        raise Refused(403, NOT_ALLOWED)
    current = settings(store)
    if not (current.enabled and has_model):
        raise Refused(403, OFF)
    midnight = now.replace(hour=0, minute=0, second=0, microsecond=0)
    use = store.coach_use(coach_id, check_in_id, midnight)
    reason = None
    if use.spent_usd >= current.daily_usd:
        reason = DAILY_LIMIT
    elif use.calls >= current.calls_per_day:
        reason = RUNNER_LIMIT
    elif replying and use.replies >= current.messages_per_check_in:
        reason = CHECK_IN_LIMIT
    if reason:
        print("coach-limit", f"reason={reason}", f"coach={coach_id[:8]}",
              f"spent_usd={use.spent_usd:.4f}", f"calls={use.calls}", flush=True)
        raise Refused(429, reason)
    return current
