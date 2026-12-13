"""Check-in push relay (LAUNCH K3). K2 spike state:

- POST /register      phone: {device_token, environment} → stored (spike: no install id yet)
- POST /run-ended     watch (background URLSession): {run_id, ended_at} → logs the delay,
                      alert push to every registered phone (spike), apns-id = run id
- POST /checkin-done  not yet; becomes /run-received in K3c
- handle_cron         Scaleway CRON trigger: sends due reminders (K3c)

APNs auth key (.p8) only on the server. Stores ids and an end time only,
no health data, deleted after a day (K5). Logs: ids and times only.
"""

import re
import uuid
from datetime import UTC, datetime

from ..auth import require_caller
from ..http import Event, HTTPError, Response, Route, json_body, json_response
from .apns import ENVIRONMENTS, ApnsClient, ApnsConfig, ApnsResult
from .store import Device, DeviceStore, store_from_env

# Text stays in the app (RunSteady/en.lproj/Localizable.strings), same as the local notification.
TITLE_KEY = "checkin.prompt.title"
BODY_KEY = "checkin.prompt.body"
# RunRouter.sessionKey on the phone: tapping the notification opens this run.
SESSION_KEY = "sessionID"

_TOKEN = re.compile(r"^[0-9a-f]{64,200}$")


def log(what: str, **fields) -> None:
    """One line per event to stdout (Scaleway Cockpit)."""
    print(what, *(f"{k}={v}" for k, v in fields.items()), flush=True)


def now() -> datetime:
    return datetime.now(UTC)


def get_store() -> DeviceStore:
    return store_from_env()


_apns: ApnsClient | None = None


def get_apns() -> ApnsClient | None:
    """Kept between warm invocations (one HTTP/2 connection, one provider token)."""
    global _apns
    if _apns is None and (config := ApnsConfig.from_env()):
        _apns = ApnsClient(config)
    return _apns


def alert_payload(run_id: str) -> dict:
    return {
        "aps": {
            "alert": {"title-loc-key": TITLE_KEY, "loc-key": BODY_KEY},
            "sound": "default",
        },
        SESSION_KEY: run_id,
    }


def should_forget(result: ApnsResult) -> bool:
    """Whether APNs' answer means this device token will never work again, so the store drops it.

    Statuses: https://developer.apple.com/documentation/usernotifications/handling-notification-responses-from-apns
    """
    # Only 410 (Unregistered / ExpiredToken): the token is dead. BadDeviceToken stays, since it
    # usually means a sandbox/production mismatch, which the spike should show, not hide.
    return result.status == 410


def _register(event: Event) -> Response:
    require_caller(event)
    body = json_body(event)
    token = str(body.get("device_token", "")).lower()
    environment = body.get("environment")
    if not _TOKEN.match(token):
        raise HTTPError(400, "device_token must be hex")
    if environment not in ENVIRONMENTS:
        raise HTTPError(400, f"environment must be one of {sorted(ENVIRONMENTS)}")
    get_store().save(Device(token, environment))
    log("register", env=environment, token=f"…{token[-8:]}")
    return json_response(200, {"ok": True})


def _parse_time(value: object) -> datetime:
    try:
        parsed = datetime.fromisoformat(str(value))
    except ValueError as e:
        raise HTTPError(400, "ended_at must be ISO 8601") from e
    if parsed.tzinfo is None:
        raise HTTPError(400, "ended_at needs a time zone")
    return parsed


def _run_ended(event: Event) -> Response:
    require_caller(event)
    body = json_body(event)
    try:
        run_id = str(uuid.UUID(str(body.get("run_id", ""))))  # canonical lowercase: a valid apns-id
    except ValueError as e:
        raise HTTPError(400, "run_id must be a UUID") from e
    ended_at = _parse_time(body.get("ended_at"))
    delay = (now() - ended_at).total_seconds()
    log("run-ended", run=run_id[:8], ended_at=ended_at.isoformat(), delay_s=f"{delay:.1f}")

    store = get_store()
    devices = store.all()
    apns = get_apns() if devices else None
    pushes = []
    if devices and apns is None:
        log("run-ended", run=run_id[:8], apns="not configured")
    for device in devices if apns else []:
        result = apns.send_alert(device.token, device.environment, alert_payload(run_id), run_id)
        log("push", run=run_id[:8], env=device.environment, token=f"…{device.token[-8:]}",
            status=result.status, reason=result.reason or "-")
        if should_forget(result):
            store.forget(device.token)
            log("forget", token=f"…{device.token[-8:]}", reason=result.reason)
        pushes.append({"environment": device.environment, "status": result.status,
                       "apns_id": result.apns_id, "reason": result.reason})
    return json_response(200, {"delay_s": round(delay, 1), "devices": len(devices),
                               "pushes": pushes})


def _not_yet(event: Event) -> Response:
    require_caller(event)
    json_body(event)
    # TODO(K3c): becomes /run-received.
    return json_response(501, {"error": "not implemented yet"})


ROUTES: dict[tuple[str, str], Route] = {
    ("POST", "/register"): _register,
    ("POST", "/run-ended"): _run_ended,
    ("POST", "/checkin-done"): _not_yet,
}


def handle_cron(_event: Event, _context: dict) -> Response:
    """Entry point for the CRON trigger (function `push-cron`, same zip)."""
    # TODO(K3c): send reminder pushes that are due and not cancelled.
    return json_response(200, {"sent": 0})
