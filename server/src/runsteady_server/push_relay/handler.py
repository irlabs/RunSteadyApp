"""Check-in push relay (LAUNCH K3). Every route needs install credentials (auth.py).

- POST /register      phone: {device_token, environment}. Creates the install on first use,
                      stores its APNs token and environment (sandbox / production).
- POST /run-ended     watch (background URLSession, at the end of a run): {run_id, ended_at,
                      remind_at?}. An alert push right away (collapse id = run id, K4) unless the
                      phone already reported the run; the reminder waits for the CRON.
- POST /run-received  phone, as soon as it has the run: {run_id}. No push for it any more, and
                      its reminder is dropped (from then on the phone's own reminder covers it, K1).
- handle_cron         Scaleway CRON (function `push-cron`, every 5 min): sends due reminders
                      (collapse id `reminder-<run id>`), then purges old rows. Opens the database
                      only when a due marker says there's work (due.py), and once a day.

APNs auth key (.p8) only on the server. Stores ids, times and app versions only, no health data,
deleted a day after the run (K5). Usage counts without ids stay longer (usage.py).
Logs: shortened ids and times only.
"""

import time
import traceback
import uuid
from collections.abc import Callable
from datetime import UTC, datetime, timedelta
from pathlib import Path

from .. import ratelimit, usage
from ..auth import register_install, require_install
from ..http import Event, HTTPError, Response, Route, json_body, json_response
from ..store import Install, RelayStore, store_from_env
from . import due
from .apns import ENVIRONMENTS, ApnsClient, ApnsConfig, ApnsResult

# Text stays in the app (RunSteady/en.lproj/Localizable.strings), same as its local notifications.
PROMPT_KEYS = ("checkin.prompt.title", "checkin.prompt.body")
REMINDER_KEYS = ("checkin.reminder.title", "checkin.reminder.body")
# RunRouter.sessionKey on the phone: tapping the notification opens this run.
SESSION_KEY = "sessionID"
# ReminderRule puts a reminder at most ~13 h after the run; anything past this is a client bug.
MAX_REMINDER_DELAY = timedelta(hours=24)
# A reminder APNs asked to retry (429, 5xx) gets a new marker this much later.
RETRY_DELAY = timedelta(minutes=5)
# The CRON tick in this UTC hour's first 5 minutes opens the database whatever the markers say:
# purge of idle installs, rate limit windows and runs no marker covers.
DAILY_HOUR = 3

_TOKEN_CHARS = frozenset("0123456789abcdef")


def log(what: str, **fields) -> None:
    """One line per event to stdout (Scaleway Cockpit)."""
    print(what, *(f"{k}={v}" for k, v in fields.items()), flush=True)


_PACKAGE = Path(__file__).resolve().parents[1]


def log_crash(route: str | None, error: Exception) -> None:
    """The runtime answers 500 and logs nothing. Types and place only: a message can hold ids."""
    ours = [frame for frame in traceback.extract_tb(error.__traceback__)
            if Path(frame.filename).is_relative_to(_PACKAGE)]
    log("error", route=route, type=type(error).__name__,
        cause=type(error.__cause__).__name__ if error.__cause__ else "-",
        at=f"{Path(ours[-1].filename).name}:{ours[-1].lineno}" if ours else "-")


def now() -> datetime:
    return datetime.now(UTC)


def get_store() -> RelayStore:
    return store_from_env()


def get_markers() -> due.Markers | None:
    return due.markers_from_env()


def _mark(markers: due.Markers | None, action: str, key: str) -> None:
    """put or delete a due marker. A failure is logged, not raised: the push matters more, and a
    missed marker only delays the work until the daily pass."""
    if markers is None:
        return
    try:
        getattr(markers, action)(key)
    except Exception as e:  # noqa: BLE001  (network, auth, S3 errors alike)
        log("marker", action=action, at=key[len(due.PREFIX):][:16], error=type(e).__name__)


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


# False until this instance served its first request: that one paid for the cold start.
_warm = False


def with_store(route: Callable[[Event, RelayStore], Response]) -> Route:
    """One store (one database connection) per request, closed afterwards. Counts limits and server
    errors (usage.py). Logs how long the request took and how much of it went to opening the
    database (Serverless SQL wakes first)."""
    def wrapped(event: Event) -> Response:
        global _warm
        cold, _warm = not _warm, True
        start = time.monotonic()
        store = get_store()
        try:
            return route(event, store)
        except Exception as e:
            if not isinstance(e, HTTPError):
                log_crash(event.get("route"), e)
            usage.count_failure(store, e, now(), usage.app_version(event))
            raise
        finally:
            store.close()
            connect_ms = getattr(store, "connect_ms", None)
            log("timing", route=event.get("route"), cold="yes" if cold else "no",
                ms=round((time.monotonic() - start) * 1000),
                db_connect_ms="-" if connect_ms is None else connect_ms)
    return wrapped


def _push(store: RelayStore, install: Install, run_id: str, t: datetime, version: str,
          *, reminder: bool) -> ApnsResult | None:
    """Sends the check-in push (or its reminder) to the install's phone and counts it under the app
    `version` that asked for it. None: nothing to send to."""
    if not install.device_token:
        log("push", run=short(run_id), install=short(install.install_id), skipped="no device token")
        return None
    apns = get_apns()
    if apns is None:
        log("push", run=short(run_id), skipped="APNs not configured")
        return None
    kind = "reminder" if reminder else "push"
    try:
        if reminder:
            result = apns.send_alert(install.device_token, install.environment,
                                     alert_payload(run_id, REMINDER_KEYS),
                                     reminder_collapse_id(run_id))
        else:
            result = apns.send_alert(install.device_token, install.environment,
                                     alert_payload(run_id, PROMPT_KEYS), run_id, apns_id=run_id)
    except Exception:
        usage.count(store, f"{kind}-failed", t, version)
        raise
    usage.count(store, f"{kind}-sent" if result.ok else f"{kind}-failed", t, version)
    log(kind, run=short(run_id), install=short(install.install_id),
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


@with_store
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


@with_store
def _run_ended(event: Event, store: RelayStore) -> Response:
    t = now()
    version = usage.app_version(event)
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
    fresh = store.run_ended(run_id, install.install_id, ended_at, remind_at, t, version)
    if fresh:  # else the phone reported it first, or the watch before
        usage.count(store, usage.RUN_ENDED, t, version)
    log("run-ended", run=short(run_id), install=short(install.install_id), delay_s=f"{delay:.1f}",
        remind_at=remind_at.isoformat() if remind_at else "-",
        state="new" if fresh else "received or repeated")
    markers = get_markers()
    if fresh and remind_at:
        _mark(markers, "put", due.reminder_key(remind_at, run_id))
    _mark(markers, "put", due.purge_key(t))
    result = _push(store, install, run_id, t, version, reminder=False) if fresh else None
    return json_response(200, {
        "delay_s": round(delay, 1),
        "pushed": bool(result and result.ok),
        "push_status": result.status if result else None,
        "reminder": (remind_at.isoformat() if remind_at and fresh else None),
    })


@with_store
def _run_received(event: Event, store: RelayStore) -> Response:
    t = now()
    install = require_install(event, store, t)
    run_id = _run_id(json_body(event))
    received = store.run_received(run_id, install.install_id, t)
    if received.first:
        usage.count(store, usage.RUN_ENDED, t, usage.app_version(event))
    markers = get_markers()
    if received.remind_at:
        _mark(markers, "delete", due.reminder_key(received.remind_at, run_id))
    _mark(markers, "put", due.purge_key(t))  # a row the phone made first, before run-ended
    log("run-received", run=short(run_id), install=short(install.install_id))
    return json_response(200, {"ok": True})


ROUTES: dict[tuple[str, str], Route] = {
    ("POST", "/register"): _register,
    ("POST", "/run-ended"): _run_ended,
    ("POST", "/run-received"): _run_received,
}


def wake_without_markers(error: Exception) -> bool:
    """The CRON couldn't list the due markers (Object Storage down, key revoked, ...).
    True: open the database anyway, as if something were due. False: skip this tick.

    Skip: an outage of hours would otherwise keep the database awake all along (~€0.12/h), and
    the markers stay, so the work happens on the first tick that can list them again. The logged
    "markers=list failed" lines show the outage in Cockpit."""
    return False


def _due_keys(t: datetime) -> list[str] | None:
    """The due markers to clear after this tick. None: skip the database this tick."""
    markers = get_markers()
    if markers is None:
        return []  # not configured: the database every tick, as before
    try:
        keys = due.due_keys(markers, t)
    except Exception as e:  # noqa: BLE001
        log("cron", markers="list failed", error=type(e).__name__)
        return [] if wake_without_markers(e) else None
    daily = t.hour == DAILY_HOUR and t.minute < 5
    return keys if keys or daily else None


def handle_cron(_event: Event, _context: dict) -> Response:
    """Entry point for the CRON trigger (function `push-cron`, same zip): due reminders, then purge.

    A reminder is marked sent unless APNs asks to try again later (429, 5xx): then it gets a new
    marker and a later tick retries it, until the run is purged."""
    t = now()
    keys = _due_keys(t)
    if keys is None:
        return json_response(200, {"sent": 0, "purged": {}, "database": False})
    markers = get_markers()
    store = get_store()
    try:
        sent = 0
        reminders = store.due_reminders(t, due.REMINDER_BATCH)
        for due_reminder in reminders:
            install = Install(due_reminder.install_id, "", due_reminder.device_token,
                              due_reminder.environment)
            result = _push(store, install, due_reminder.run_id, t,
                           due_reminder.app_version or usage.UNKNOWN, reminder=True)
            if result is None or not (result.status == 429 or result.status >= 500):
                store.mark_reminded(due_reminder.run_id, t)
            else:
                _mark(markers, "put", due.reminder_key(t + RETRY_DELAY, due_reminder.run_id))
            sent += bool(result and result.ok)
        if len(reminders) == due.REMINDER_BATCH:  # more waiting than one pass takes
            _mark(markers, "put", due.key(t, "more"))
        purged = store.purge(t)
        for key in keys:  # only now: a tick that failed above leaves them for the next one
            _mark(markers, "delete", key)
        log("cron", reminders=sent, markers=len(keys),
            **{f"purged_{k}": v for k, v in purged.items()})
        return json_response(200, {"sent": sent, "purged": purged, "database": True})
    except Exception as e:
        log_crash("cron", e)
        usage.count_failure(store, e, t, usage.UNKNOWN)
        raise
    finally:
        store.close()
