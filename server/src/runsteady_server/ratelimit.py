"""Rate limits (K3b): fixed one-hour windows counted in the database (`rate_limits`), so they hold
across function instances and cold starts. Per install for every authenticated request, plus global
caps on what costs or could be abused: new installs and run pushes. Over a limit: 429.

Counted only after the caller is known (a request with wrong credentials is refused before it
counts), so strangers can't use up a real install's budget. Old windows are purged by the CRON.
"""

from datetime import datetime, timedelta

from .http import HTTPError
from .store import RelayStore

WINDOW = timedelta(hours=1)

# A phone registers on token changes and weekly, reports each run once (plus retries); the watch
# uploads once per run. 60 an hour is far above that, and low enough to stop a runaway client.
PER_INSTALL = 60
# Global caps, sized for the beta; raise them when the numbers say so (logs: "rate-limit").
NEW_INSTALLS = 200
RUN_PUSHES = 1000
# The coach's own, so a long chat can't get a run upload refused. Requests, refused ones included;
# what the model may cost is up to coach_proxy/limits.py.
PER_COACH = 120
NEW_COACHES = 200


class LimitReached(HTTPError):
    """`first`: the request that crossed the limit, not a later one in the same window."""

    def __init__(self, first: bool) -> None:
        super().__init__(429, "too many requests")
        self.first = first


def window_start(now: datetime, window: timedelta = WINDOW) -> datetime:
    seconds = int(window.total_seconds())
    return datetime.fromtimestamp(int(now.timestamp()) // seconds * seconds, tz=now.tzinfo)


def check(store: RelayStore, bucket: str, limit: int, now: datetime) -> None:
    hits = store.hit(bucket, window_start(now))
    if hits > limit:
        kind, _, an_id = bucket.partition(":")
        print("rate-limit", f"bucket={kind}{':' if an_id else ''}{an_id[:8]}", f"hits={hits}",
              flush=True)
        raise LimitReached(first=hits == limit + 1)


def per_install(store: RelayStore, install_id: str, now: datetime) -> None:
    check(store, f"install:{install_id}", PER_INSTALL, now)


def new_install(store: RelayStore, now: datetime) -> None:
    check(store, "new-installs", NEW_INSTALLS, now)


def run_push(store: RelayStore, now: datetime) -> None:
    check(store, "run-pushes", RUN_PUSHES, now)


def per_coach(store: RelayStore, coach_id: str, now: datetime) -> None:
    check(store, f"coach:{coach_id}", PER_COACH, now)


def new_coach(store: RelayStore, now: datetime) -> None:
    check(store, "new-coaches", NEW_COACHES, now)
