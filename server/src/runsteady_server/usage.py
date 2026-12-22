"""Usage counts (DA3) for the dashboard: how often what happened, per hour and app version. No ids.
The server keeps nothing else about usage: runs are deleted a day after they end.

Counted while the request has the database open anyway, so a count never wakes it. A count that
fails is logged and dropped: the push matters more.

- run-ended        a run id seen for the first time, from the watch (/run-ended) or the phone
                   (/run-received). With the phone in reach the watch doesn't upload at all.
- push-sent/-failed, reminder-sent/-failed
                   APNs' answer. A reminder APNs asks to retry counts as failed every time.
- limit-reached    once per limit and hour, however many requests it refuses
- server-error     an exception or a 5xx answer, in a request or the CRON
"""

import re
from datetime import datetime

from .http import Event, HTTPError, header
from .ratelimit import LimitReached, window_start
from .store import RelayStore

VERSION_HEADER = "X-App-Version"
# AppVersion.header (RunSteadyKit): "0.8.9+261222.181500". Anything else isn't one of our apps.
_VERSION = re.compile(r"\d{1,4}(\.\d{1,4}){0,3}\+\d{1,12}(\.\d{1,12})?", re.ASCII)
UNKNOWN = "unknown"

RUN_ENDED = "run-ended"
LIMIT_REACHED = "limit-reached"
SERVER_ERROR = "server-error"


def app_version(event: Event) -> str:
    value = header(event, VERSION_HEADER) or ""
    return value if _VERSION.fullmatch(value) else UNKNOWN


def count(store: RelayStore, what: str, now: datetime, version: str) -> None:
    try:
        store.count(window_start(now), version, what)
    except Exception as e:  # noqa: BLE001  (never the caller's problem)
        print("usage", f"event={what}", f"error={type(e).__name__}", flush=True)


def count_failure(store: RelayStore, error: Exception, now: datetime, version: str) -> None:
    """For a request (or the CRON) that ended in `error`. Client mistakes (4xx) don't count."""
    if isinstance(error, LimitReached):
        what = LIMIT_REACHED if error.first else None
    elif isinstance(error, HTTPError) and error.status < 500:
        what = None
    else:
        what = SERVER_ERROR
    # Not open: the database is what failed, and trying again would only add a timeout.
    if what and store.is_open:
        count(store, what, now, version)
