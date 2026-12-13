"""Check-in push relay (LAUNCH K3). Every route needs install credentials (auth.py).

- POST /register      phone: {device_token, environment}. Creates the install on first use,
                      stores its APNs token and environment (sandbox / production).
- POST /run-ended     watch (background URLSession, at the end of a run): {run_id, ended_at,
                      remind_at?}. An alert push right away (collapse id = run id, K4) unless the
                      phone already reported the run; the reminder waits for the CRON.
- POST /run-received  phone, as soon as it has the run: {run_id}. No push for it any more, and
                      its reminder is dropped (from then on the phone's own reminder covers it, K1).
- handle_cron         Scaleway CRON (function `push-cron`, every 5 min): sends due reminders
                      (collapse id `reminder-<run id>`), then purges old rows.

APNs auth key (.p8) only on the server. Stores ids and times only, no health data, deleted a day
after the run (K5). Logs: shortened ids and times only.
"""

import uuid
from collections.abc import Callable
from datetime import UTC, datetime, timedelta

from .. import ratelimit
from ..auth import register_install, require_install
from ..http import Event, HTTPError, Response, Route, json_body, json_response
from ..store import Install, RelayStore, store_from_env
from .apns import ENVIRONMENTS, ApnsClient, ApnsConfig, ApnsResult

# Text stays in the app (RunSteady/en.lproj/Localizable.strings), same as its local notifications.
PROMPT_KEYS = ("checkin.prompt.title", "checkin.prompt.body")
REMINDER_KEYS = ("checkin.reminder.title", "checkin.reminder.body")
# RunRouter.sessionKey on the phone: tapping the notification opens this run.
SESSION_KEY = "sessionID"
# ReminderRule puts a reminder at most ~13 h after the run; anything past this is a client bug.
MAX_REMINDER_DELAY = timedelta(hours=24)

_TOKEN_CHARS = frozenset("0123456789abcdef")


def log(what: str, **fields) -> None:
    """One line per event to stdout (Scaleway Cockpit)."""
    print(what, *(f"{k}={v}" for k, v in fields.items()), flush=True)


def now() -> datetime:
    return datetime.now(UTC)


def get_store() -> RelayStore:
    return store_from_env()


_apns: ApnsClient | None = None


def get_apns() -> ApnsClient | None:
    """Kept between warm invocations (one HTTP/2 connection, one provider token)."""
    global _apns
    if _apns is None and (config := ApnsConfig.from_env()):
        _apns = ApnsClient(config)
    return _apns


def alert_payload(run_id: str, keys: tuple[str, str]) -> dict:
    title, body = keys
    return {
        "aps": {"alert": {"title-loc-key": title, "loc-key": body}, "sound": "default"},
        SESSION_KEY: run_id,
    }


def reminder_collapse_id(run_id: str) -> str:
    """Its own collapse id, or the reminder would replace the first notification. The phone's local
    reminder (K1) uses the same, with the run id in Swift's uppercase."""
    return f"reminder-{run_id}"


def should_forget(result: ApnsResult) -> bool:
    """Whether APNs' answer means this device token will never work again, so the store drops it.

    Statuses: https://developer.apple.com/documentation/usernotifications/handling-notification-responses-from-apns
    """
    # Only 410 (Unregistered / ExpiredToken): the token is dead. BadDeviceToken stays, since it
    # usually means a sandbox/production mismatch, which the logs should show, not hide.
    return result.status == 410


def short(an_id: str) -> str:
    return an_id[:8]


def _with_store(route: Callable[[Event, RelayStore], Response]) -> Route:
    """One store (one database connection) per request, closed afterwards."""
    def wrapped(event: Event) -> Response:
        store = get_store()
        try:
            return route(event, store)
        finally:
            store.close()
    return wrapped


def _push(store: RelayStore, install: Install, run_id: str, *, reminder: bool) -> ApnsResult | None:
    """Sends the check-in push (or its reminder) to the install's phone. None: nothing to send to."""
    if not install.device_token:
        log("push", run=short(run_id), install=short(install.install_id), skipped="no device token")
        return None
    apns = get_apns()
    if apns is None:
        log("push", run=short(run_id), skipped="APNs not configured")
        return None
    if reminder:
        result = apns.send_alert(install.device_token, install.environment,
                                 alert_payload(run_id, REMINDER_KEYS), reminder_collapse_id(run_id))
    else:
        result = apns.send_alert(install.device_token, install.environment,
                                 alert_payload(run_id, PROMPT_KEYS), run_id, apns_id=run_id)
    log("reminder" if reminder else "push", run=short(run_id), install=short(install.install_id),
        env=install.environment, status=result.status, reason=result.reason or "-")
    if should_forget(result):
        store.forget_device(install.install_id)
        log("forget", install=short(install.install_id), reason=result.reason)
    return result


def _run_id(body: dict) -> str:
    try:
        return str(uuid.UUID(str(body.get("run_id", ""))))  # canonical lowercase: a valid apns-id
    except ValueError as e:
        raise HTTPError(400, "run_id must be a UUID") from e


def _time(body: dict, field: str) -> datetime:
    try:
        parsed = datetime.fromisoformat(str(body.get(field)))
    except ValueError as e:
        raise HTTPError(400, f"{field} must be ISO 8601") from e
    if parsed.tzinfo is None:
        raise HTTPError(400, f"{field} needs a time zone")
    return parsed


@_with_store
def _register(event: Event, store: RelayStore) -> Response:
    t = now()
    install, created = register_install(event, store, t)
    body = json_body(event)
    token = str(body.get("device_token", "")).lower()
    environment = body.get("environment")
    if not (64 <= len(token) <= 200 and set(token) <= _TOKEN_CHARS):
        raise HTTPError(400, "device_token must be hex")
    if environment not in ENVIRONMENTS:
        raise HTTPError(400, f"environment must be one of {sorted(ENVIRONMENTS)}")
    store.set_device(install.install_id, token, environment)
    log("register", install=short(install.install_id), new=created, env=environment,
        token=f"…{token[-8:]}")
    return json_response(200, {"ok": True, "new": created})


@_with_store
def _run_ended(event: Event, store: RelayStore) -> Response:
    t = now()
    install = require_install(event, store, t)
    body = json_body(event)
    run_id = _run_id(body)
    ended_at = _time(body, "ended_at")
    remind_at = _time(body, "remind_at") if body.get("remind_at") is not None else None
    if remind_at and not ended_at < remind_at <= ended_at + MAX_REMINDER_DELAY:
        raise HTTPError(400, "remind_at must fall within a day after ended_at")
    if remind_at and remind_at <= t:
        remind_at = None  # a late upload: the push itself is the reminder
    ratelimit.run_push(store, t)

    delay = (t - ended_at).total_seconds()
    fresh = store.run_ended(run_id, install.install_id, ended_at, remind_at, t)
    log("run-ended", run=short(run_id), install=short(install.install_id), delay_s=f"{delay:.1f}",
        remind_at=remind_at.isoformat() if remind_at else "-",
        state="new" if fresh else "received or repeated")
    result = _push(store, install, run_id, reminder=False) if fresh else None
    return json_response(200, {
        "delay_s": round(delay, 1),
        "pushed": bool(result and result.ok),
        "push_status": result.status if result else None,
        "reminder": (remind_at.isoformat() if remind_at and fresh else None),
    })


@_with_store
def _run_received(event: Event, store: RelayStore) -> Response:
    t = now()
    install = require_install(event, store, t)
    run_id = _run_id(json_body(event))
    store.run_received(run_id, install.install_id, t)
    log("run-received", run=short(run_id), install=short(install.install_id))
    return json_response(200, {"ok": True})


ROUTES: dict[tuple[str, str], Route] = {
    ("POST", "/register"): _register,
    ("POST", "/run-ended"): _run_ended,
    ("POST", "/run-received"): _run_received,
}


def handle_cron(_event: Event, _context: dict) -> Response:
    """Entry point for the CRON trigger (function `push-cron`, same zip): due reminders, then purge.

    A reminder is marked sent unless APNs asks to try again later (429, 5xx): then the next run
    retries it, until the run is purged."""
    t = now()
    store = get_store()
    try:
        sent = 0
        for due in store.due_reminders(t):
            install = Install(due.install_id, "", due.device_token, due.environment)
            result = _push(store, install, due.run_id, reminder=True)
            if result is None or not (result.status == 429 or result.status >= 500):
                store.mark_reminded(due.run_id, t)
            sent += bool(result and result.ok)
        purged = store.purge(t)
        log("cron", reminders=sent, **{f"purged_{k}": v for k, v in purged.items()})
        return json_response(200, {"sent": sent, "purged": purged})
    finally:
        store.close()
