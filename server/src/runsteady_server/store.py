"""Relay storage (K3a): app installs, runs waiting for their check-in, rate limit counters, usage
counts (DA3).

Deployed: Serverless SQL (DATABASE_URL, role readwrite; the tables come from migrations/, applied
by deploy/deploy with the deploy key). Local and tests: memory. One store per request (`close()`
at the end): Serverless SQL drops idle connections, so none is kept between invocations.

Times always come from the caller (`now`), so the handler's clock decides, also in Postgres.
Only ids, times and app versions are stored (K5); retention below, enforced by `purge` from the
CRON.
"""

import os
import ssl
import time
from dataclasses import dataclass, replace
from datetime import datetime, timedelta
from typing import NamedTuple, Protocol
from urllib.parse import parse_qs, unquote, urlparse

RUN_RETENTION = timedelta(hours=24)  # after the run ended (or was first reported)
INSTALL_RETENTION = timedelta(days=90)  # without any authenticated request
RATE_RETENTION = timedelta(days=1)
USAGE_RETENTION = timedelta(days=400)  # a year and a month, to compare with the same month last year


@dataclass(frozen=True)
class Install:
    install_id: str
    secret_hash: str
    device_token: str | None = None
    environment: str | None = None


@dataclass(frozen=True)
class DueReminder:
    run_id: str
    install_id: str
    device_token: str
    environment: str
    app_version: str | None  # of the app that asked for it; None: from before DA3


class Received(NamedTuple):
    first: bool  # nobody reported this run before
    remind_at: datetime | None  # the reminder this cancels, so its due marker can go (due.py)


class RelayStore(Protocol):
    @property
    def is_open(self) -> bool: ...
    def install(self, install_id: str) -> Install | None: ...
    def create_install(self, install_id: str, secret_hash: str, now: datetime) -> bool: ...
    def set_device(self, install_id: str, token: str, environment: str) -> None: ...
    def forget_device(self, install_id: str) -> None: ...
    def touch(self, install_id: str, now: datetime) -> None: ...
    def run_ended(self, run_id: str, install_id: str, ended_at: datetime,
                  remind_at: datetime | None, now: datetime, app_version: str) -> bool: ...
    def run_received(self, run_id: str, install_id: str, now: datetime) -> Received: ...
    def due_reminders(self, now: datetime, limit: int = 100) -> list[DueReminder]: ...
    def mark_reminded(self, run_id: str, now: datetime) -> None: ...
    def purge(self, now: datetime) -> dict[str, int]: ...
    def hit(self, bucket: str, window_start: datetime) -> int: ...
    def count(self, hour: datetime, app_version: str, event: str) -> None: ...
    def close(self) -> None: ...


@dataclass
class _Run:
    install_id: str
    created_at: datetime
    ended_at: datetime | None = None
    remind_at: datetime | None = None
    received_at: datetime | None = None
    reminded_at: datetime | None = None
    app_version: str | None = None


class MemoryStore:
    """Same rules as PostgresStore, for tests and local runs."""

    is_open = True

    def __init__(self) -> None:
        self.installs: dict[str, Install] = {}
        self.last_seen: dict[str, datetime] = {}
        self.runs: dict[str, _Run] = {}
        self.rates: dict[tuple[str, datetime], int] = {}
        self.usage: dict[tuple[datetime, str, str], int] = {}  # (hour, app version, event)

    def install(self, install_id: str) -> Install | None:
        return self.installs.get(install_id)

    def create_install(self, install_id: str, secret_hash: str, now: datetime) -> bool:
        if install_id in self.installs:
            return False
        self.installs[install_id] = Install(install_id, secret_hash)
        self.last_seen[install_id] = now
        return True

    def set_device(self, install_id: str, token: str, environment: str) -> None:
        # One install per phone: a token another install had (app reinstalled) moves here.
        for other in [i for i in self.installs.values()
                      if i.device_token == token and i.install_id != install_id]:
            self.installs[other.install_id] = replace(other, device_token=None, environment=None)
        self.installs[install_id] = replace(self.installs[install_id], device_token=token,
                                            environment=environment)

    def forget_device(self, install_id: str) -> None:
        if install := self.installs.get(install_id):
            self.installs[install_id] = replace(install, device_token=None, environment=None)

    def touch(self, install_id: str, now: datetime) -> None:
        if install_id in self.installs:
            self.last_seen[install_id] = now

    def run_ended(self, run_id: str, install_id: str, ended_at: datetime,
                  remind_at: datetime | None, now: datetime, app_version: str) -> bool:
        run = self.runs.get(run_id)
        if run is None:
            self.runs[run_id] = _Run(install_id, now, ended_at, remind_at, app_version=app_version)
            return True
        if run.install_id != install_id or run.ended_at is not None:
            return False  # a repeated upload, or not this install's run
        run.ended_at, run.remind_at, run.app_version = ended_at, remind_at, app_version
        return run.received_at is None

    def run_received(self, run_id: str, install_id: str, now: datetime) -> Received:
        first = run_id not in self.runs
        run = self.runs.setdefault(run_id, _Run(install_id, now))
        if run.install_id == install_id and run.received_at is None:
            run.received_at = now
            return Received(first, run.remind_at)
        return Received(False, None)

    def due_reminders(self, now: datetime, limit: int = 100) -> list[DueReminder]:
        due = []
        for run_id, run in sorted(self.runs.items(), key=lambda item: item[1].remind_at or now):
            install = self.installs.get(run.install_id)
            if (run.remind_at and run.remind_at <= now and run.received_at is None
                    and run.reminded_at is None and install and install.device_token):
                due.append(DueReminder(run_id, run.install_id, install.device_token,
                                       install.environment, run.app_version))
        return due[:limit]

    def mark_reminded(self, run_id: str, now: datetime) -> None:
        if run := self.runs.get(run_id):
            run.reminded_at = now

    def purge(self, now: datetime) -> dict[str, int]:
        cutoff = now - RUN_RETENTION
        old_runs = [r for r, run in self.runs.items()
                    if run.created_at < cutoff and (run.ended_at is None or run.ended_at < cutoff)]
        idle = [i for i, seen in self.last_seen.items() if seen < now - INSTALL_RETENTION]
        for install_id in idle:
            del self.installs[install_id], self.last_seen[install_id]
            old_runs += [r for r, run in self.runs.items() if run.install_id == install_id]
        for run_id in set(old_runs):
            del self.runs[run_id]
        old_rates = [key for key in self.rates if key[1] < now - RATE_RETENTION]
        for key in old_rates:
            del self.rates[key]
        old_counts = [key for key in self.usage if key[0] < now - USAGE_RETENTION]
        for key in old_counts:
            del self.usage[key]
        return {"runs": len(set(old_runs)), "installs": len(idle), "rate_limits": len(old_rates),
                "usage_counts": len(old_counts)}

    def hit(self, bucket: str, window_start: datetime) -> int:
        key = (bucket, window_start)
        self.rates[key] = self.rates.get(key, 0) + 1
        return self.rates[key]

    def count(self, hour: datetime, app_version: str, event: str) -> None:
        key = (hour, app_version, event)
        self.usage[key] = self.usage.get(key, 0) + 1

    def close(self) -> None:
        pass


# Serverless SQL wakes from zero CPU first: usually 2 to 8 s, but on 2026-12-23 about 31 s. Below the
# functions' 90 s (deploy/deploy), with room for a cold start and the push.
CONNECT_TIMEOUT = 60


def connect(url: str):
    """A pg8000 connection from postgres://user:password@host:port/db. TLS (verified) unless the
    URL says sslmode=disable (a local test database)."""
    import pg8000.native  # only where a database is configured

    parts = urlparse(url)
    plain = parse_qs(parts.query).get("sslmode") == ["disable"]
    return pg8000.native.Connection(
        user=unquote(parts.username or ""),
        password=unquote(parts.password or ""),
        host=parts.hostname,
        port=parts.port or 5432,
        database=parts.path.lstrip("/") or None,
        ssl_context=None if plain else ssl.create_default_context(),
        timeout=CONNECT_TIMEOUT,
    )


class PostgresStore:
    """One connection, opened on first use and closed by `close()`. Each statement commits on its
    own (pg8000's autocommit outside an explicit transaction)."""

    def __init__(self, url: str) -> None:
        self._url = url
        self._conn = None
        self.connect_ms: int | None = None  # how long opening the connection took (for the log)

    def _run(self, sql: str, **params):
        if self._conn is None:
            start = time.monotonic()
            self._conn = connect(self._url)
            self.connect_ms = round((time.monotonic() - start) * 1000)
        return self._conn.run(sql, **params)

    @property
    def is_open(self) -> bool:
        return self._conn is not None

    def close(self) -> None:
        if self._conn is not None:
            try:
                self._conn.close()
            finally:
                self._conn = None

    def install(self, install_id: str) -> Install | None:
        rows = self._run("SELECT secret_hash, device_token, environment FROM installs "
                         "WHERE install_id = CAST(:i AS uuid)", i=install_id)
        if not rows:
            return None
        secret_hash, token, environment = rows[0]
        return Install(install_id, secret_hash, token, environment)

    def create_install(self, install_id: str, secret_hash: str, now: datetime) -> bool:
        rows = self._run(
            "INSERT INTO installs (install_id, secret_hash, created_at, last_seen_at) "
            "VALUES (CAST(:i AS uuid), :h, :now, :now) ON CONFLICT (install_id) DO NOTHING "
            "RETURNING install_id", i=install_id, h=secret_hash, now=now)
        return bool(rows)

    def set_device(self, install_id: str, token: str, environment: str) -> None:
        self._run("UPDATE installs SET device_token = NULL, environment = NULL "
                  "WHERE device_token = :t AND install_id <> CAST(:i AS uuid)", t=token, i=install_id)
        self._run("UPDATE installs SET device_token = :t, environment = :e "
                  "WHERE install_id = CAST(:i AS uuid)", t=token, e=environment, i=install_id)

    def forget_device(self, install_id: str) -> None:
        self._run("UPDATE installs SET device_token = NULL, environment = NULL "
                  "WHERE install_id = CAST(:i AS uuid)", i=install_id)

    def touch(self, install_id: str, now: datetime) -> None:
        self._run("UPDATE installs SET last_seen_at = :now WHERE install_id = CAST(:i AS uuid)",
                  i=install_id, now=now)

    def run_ended(self, run_id: str, install_id: str, ended_at: datetime,
                  remind_at: datetime | None, now: datetime, app_version: str) -> bool:
        # New row: push. A row the phone made first (ended_at NULL): fill it in, received, no push.
        # A repeated upload, or another install's run id: no row comes back, no push.
        rows = self._run(
            "INSERT INTO runs (run_id, install_id, ended_at, remind_at, created_at, app_version) "
            "VALUES (CAST(:r AS uuid), CAST(:i AS uuid), :ended, :remind, :now, :v) "
            "ON CONFLICT (run_id) DO UPDATE SET ended_at = EXCLUDED.ended_at, "
            "remind_at = EXCLUDED.remind_at, app_version = EXCLUDED.app_version "
            "WHERE runs.install_id = EXCLUDED.install_id AND runs.ended_at IS NULL "
            "RETURNING received_at",
            r=run_id, i=install_id, ended=ended_at, remind=remind_at, now=now, v=app_version)
        return bool(rows) and rows[0][0] is None

    def run_received(self, run_id: str, install_id: str, now: datetime) -> Received:
        # Only a row the watch made has an ended_at. No row back: received before, or not its run.
        rows = self._run(
            "INSERT INTO runs (run_id, install_id, received_at, created_at) "
            "VALUES (CAST(:r AS uuid), CAST(:i AS uuid), :now, :now) "
            "ON CONFLICT (run_id) DO UPDATE SET received_at = EXCLUDED.received_at "
            "WHERE runs.install_id = EXCLUDED.install_id AND runs.received_at IS NULL "
            "RETURNING ended_at IS NULL, remind_at",
            r=run_id, i=install_id, now=now)
        return Received(*rows[0]) if rows else Received(False, None)

    def due_reminders(self, now: datetime, limit: int = 100) -> list[DueReminder]:
        rows = self._run(
            "SELECT r.run_id, r.install_id, i.device_token, i.environment, r.app_version "
            "FROM runs r JOIN installs i USING (install_id) "
            "WHERE r.remind_at <= :now AND r.received_at IS NULL AND r.reminded_at IS NULL "
            "AND i.device_token IS NOT NULL ORDER BY r.remind_at LIMIT :limit",
            now=now, limit=limit)
        return [DueReminder(str(run), str(install), *rest) for run, install, *rest in rows]

    def mark_reminded(self, run_id: str, now: datetime) -> None:
        self._run("UPDATE runs SET reminded_at = :now WHERE run_id = CAST(:r AS uuid)",
                  r=run_id, now=now)

    def purge(self, now: datetime) -> dict[str, int]:
        cutoff = now - RUN_RETENTION
        runs = self._run("DELETE FROM runs WHERE created_at < :c AND (ended_at IS NULL OR "
                         "ended_at < :c) RETURNING 1", c=cutoff)
        # Their runs go with them (ON DELETE CASCADE).
        installs = self._run("DELETE FROM installs WHERE last_seen_at < :c RETURNING 1",
                             c=now - INSTALL_RETENTION)
        rates = self._run("DELETE FROM rate_limits WHERE window_start < :c RETURNING 1",
                          c=now - RATE_RETENTION)
        counts = self._run("DELETE FROM usage_counts WHERE hour < :c RETURNING 1",
                           c=now - USAGE_RETENTION)
        return {"runs": len(runs), "installs": len(installs), "rate_limits": len(rates),
                "usage_counts": len(counts)}

    def hit(self, bucket: str, window_start: datetime) -> int:
        rows = self._run(
            "INSERT INTO rate_limits (bucket, window_start, hits) VALUES (:b, :w, 1) "
            "ON CONFLICT (bucket, window_start) DO UPDATE SET hits = rate_limits.hits + 1 "
            "RETURNING hits", b=bucket, w=window_start)
        return rows[0][0]

    def count(self, hour: datetime, app_version: str, event: str) -> None:
        self._run("INSERT INTO usage_counts (hour, app_version, event, count) "
                  "VALUES (:h, :v, :e, 1) ON CONFLICT (hour, app_version, event) "
                  "DO UPDATE SET count = usage_counts.count + 1", h=hour, v=app_version, e=event)


_memory = MemoryStore()


def store_from_env() -> RelayStore:
    url = os.environ.get("DATABASE_URL", "")
    return PostgresStore(url) if url else _memory
