"""Due markers: lets the CRON skip the database when nothing is due (cost).

Serverless SQL bills compute for every 5 minutes it's awake, so a 5-minute CRON that queries it keeps
it awake all day (~€85/month). Instead, every piece of database work with a time gets an empty
object in Object Storage named after that time: `due/<UTC time>_<what>`. S3 lists keys sorted, so the
CRON lists `due/`, and only when a key's time has come does it open the database. Requests are free.

- reminder  `due/<remind_at>_<run id>`, written by run-ended, deleted by run-received.
- purge     `due/<hour>_purge`, one per hour, about a day after a run (RUN_RETENTION). Runs from
            the same hour share it.

One key per job, never a shared "next due" value, so concurrent writers can't overwrite each other.
A stale marker (a run received after all) only costs one database wake that finds nothing.

Deployed: bucket DUE_BUCKET, keys S3_ACCESS_KEY / S3_SECRET_KEY. Not configured (local, tests):
`markers_from_env()` gives None and the CRON opens the database every time, as before.
"""

import os
from datetime import UTC, datetime, timedelta
from typing import Protocol

from ..s3 import S3Client, S3Config
from ..store import RUN_RETENTION

PREFIX = "due/"
# Reminders one CRON tick sends at most (RelayStore.due_reminders' limit).
REMINDER_BATCH = 100
_TIME = "%Y%m%dT%H%M%SZ"
_TIME_LEN = 16


class Markers(Protocol):
    def put(self, key: str) -> None: ...
    def delete(self, key: str) -> None: ...
    def list_keys(self, prefix: str) -> list[str]: ...


def key(at: datetime, what: str) -> str:
    return f"{PREFIX}{at.astimezone(UTC).strftime(_TIME)}_{what}"


def key_time(a_key: str) -> datetime | None:
    try:
        return datetime.strptime(a_key[len(PREFIX):][:_TIME_LEN], _TIME).replace(tzinfo=UTC)
    except ValueError:
        return None


def reminder_key(remind_at: datetime, run_id: str) -> str:
    return key(remind_at, run_id)


def purge_key(run_created: datetime) -> str:
    """The start of the hour after `run_created + RUN_RETENTION`: then the run is past retention
    (purge deletes rows created before now - RUN_RETENTION)."""
    t = (run_created + RUN_RETENTION).astimezone(UTC)
    return key(t.replace(minute=0, second=0, microsecond=0) + timedelta(hours=1), "purge")


def due_keys(markers: Markers, now: datetime) -> list[str]:
    """Keys whose time has come. Sorted, so the first one that's later ends the list."""
    due = []
    for k in markers.list_keys(PREFIX):
        t = key_time(k)
        if t is None:
            continue  # not ours; leave it
        if t > now:
            break
        due.append(k)
    return due


class MemoryMarkers:
    def __init__(self) -> None:
        self.keys: set[str] = set()

    def put(self, key: str) -> None:
        self.keys.add(key)

    def delete(self, key: str) -> None:
        self.keys.discard(key)

    def list_keys(self, prefix: str) -> list[str]:
        return sorted(k for k in self.keys if k.startswith(prefix))


_client: S3Client | None = None


def markers_from_env() -> Markers | None:
    """Kept between warm invocations (one HTTP connection)."""
    global _client
    bucket = os.environ.get("DUE_BUCKET", "")
    if not bucket:
        return None
    if _client is None:
        _client = S3Client(S3Config(bucket, os.environ["S3_ACCESS_KEY"],
                                    os.environ["S3_SECRET_KEY"]))
    return _client
