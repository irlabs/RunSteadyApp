"""What Scaleway costs (DA1), from the FinOps API through the `scw` CLI.

The big charges (database CPU, functions) are one running total for the whole month: asking for a
shorter period only divides that total by its length. So `collect` saves the month's total every
hour, and `costs` takes the differences.

Scaleway counts now and then, not on every request (`updated_at`). A difference therefore belongs to
the time between two counts, however long that was: also when the laptop slept.
"""

import json
import os
import shutil
import sqlite3
import subprocess
import time
from collections.abc import Callable
from dataclasses import dataclass, replace
from datetime import UTC, datetime, timedelta

from . import db

# Read-only: BillingReadOnly + ProjectReadOnly. The key stays in the CLI's own config.
PROFILE = os.environ.get("DASHBOARD_SCW_PROFILE", "runsteady-dashboard")
# A month's total can still move after its end; until then last month is fetched too.
# A guess: how late Scaleway counts the last hours isn't documented.
SETTLE = timedelta(days=3)
# After waking, the Mac needs a moment to get back online.
RETRY_WAITS = (20, 60)


class FetchError(Exception):
    pass


@dataclass(frozen=True, order=True)
class Month:
    """A billing month, UTC."""
    year: int
    month: int

    @classmethod
    def of(cls, t: datetime) -> "Month":
        t = t.astimezone(UTC)
        return cls(t.year, t.month)

    @classmethod
    def parse(cls, text: str) -> "Month":
        year, month = text.split("-")
        return cls(int(year), int(month))

    def __str__(self) -> str:
        return f"{self.year:04}-{self.month:02}"

    @property
    def start(self) -> datetime:
        return datetime(self.year, self.month, 1, tzinfo=UTC)

    @property
    def end(self) -> datetime:
        return self.next().start

    def next(self) -> "Month":
        return Month(self.year + self.month // 12, self.month % 12 + 1)


@dataclass(frozen=True)
class Charge:
    """One resource's running total for one SKU."""
    resource_id: str
    resource_name: str
    project_name: str
    sku: str
    currency: str
    nanos: int
    updated_at: datetime

    @property
    def key(self) -> tuple[str, str, str]:
        return self.resource_id, self.sku, self.currency


@dataclass(frozen=True)
class Cost:
    """What a resource cost between two counts. Nothing is known about when in between."""
    start: datetime
    end: datetime
    resource_id: str
    resource_name: str
    project_name: str
    sku: str
    currency: str
    nanos: int  # below zero when Scaleway corrected its total


# --- Fetching --------------------------------------------------------------------------


def months_to_collect(last: Month | None, now: datetime) -> list[Month]:
    """Every month since the last one fetched, so a long gap loses nothing, and last month while
    it settles."""
    current = Month.of(now)
    month = last or current
    if now - current.start < SETTLE:
        month = min(month, Month.of(current.start - timedelta(days=1)))
    months = []
    while month <= current:
        months.append(month)
        month = month.next()
    return months


def parse(answer: str, month: Month) -> list[Charge]:
    """The answer's charges added up per resource and SKU: storage comes in many pieces."""
    totals: dict[tuple, Charge] = {}
    for row in json.loads(answer):
        # A month without charges gets the current month's, clamped to €0.
        if not month.start <= datetime.fromisoformat(row["start_date"]) < month.end:
            continue
        price = row["price"]
        charge = Charge(row["resource_id"], row["resource_name"], row["project_name"], row["sku"],
                        price["currency_code"], price["units"] * 1_000_000_000 + price["nanos"],
                        datetime.fromisoformat(row["updated_at"]))
        if before := totals.get(charge.key):
            charge = replace(charge, nanos=before.nanos + charge.nanos,
                             updated_at=max(before.updated_at, charge.updated_at))
        totals[charge.key] = charge
    return list(totals.values())


def fetch(month: Month, run=subprocess.run) -> list[Charge]:
    """The month's totals so far. The CLI follows the API's pages itself."""
    stamp = "%Y-%m-%dT%H:%M:%SZ"
    command = [shutil.which("scw") or "scw", "-p", PROFILE, "billing", "charge", "list",
               f"start-date-after={month.start.strftime(stamp)}",
               f"end-date-before={month.end.strftime(stamp)}",
               "clamp-to-time-range=true", "page-size=100", "-o", "json"]
    try:
        result = run(command, capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.TimeoutExpired) as e:
        raise FetchError(f"scw: {e}") from e
    if result.returncode != 0:
        raise FetchError(f"scw: {(result.stderr or result.stdout).strip()[:500]}")
    try:
        return parse(result.stdout, month)
    except (ValueError, KeyError, TypeError) as e:
        raise FetchError(f"unexpected answer from scw: {e!r}") from e


# --- Snapshots ----------------------------------------------------------------------------


def last_month(conn: sqlite3.Connection) -> Month | None:
    text = conn.execute("SELECT max(month) FROM scaleway_fetches").fetchone()[0]
    return Month.parse(text) if text else None


def save(conn: sqlite3.Connection, month: Month, fetched_at: datetime,
         charges: list[Charge]) -> None:
    updated_at = max((c.updated_at for c in charges), default=None)
    with conn:
        fetch_id = conn.execute(
            "INSERT INTO scaleway_fetches (month, fetched_at, updated_at) VALUES (?, ?, ?)",
            (str(month), db.to_text(fetched_at), updated_at and db.to_text(updated_at))).lastrowid
        conn.executemany(
            "INSERT INTO scaleway_charges VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            [(fetch_id, c.resource_id, c.resource_name, c.project_name, c.sku, c.currency, c.nanos,
              db.to_text(c.updated_at)) for c in charges])


def collect(conn: sqlite3.Connection, now: datetime,
            fetch: Callable[[Month], list[Charge]] = fetch,
            sleep: Callable[[float], None] = time.sleep) -> list[tuple[Month, list[Charge]]]:
    collected = []
    for month in months_to_collect(last_month(conn), now):
        charges = _with_retries(lambda month=month: fetch(month), sleep)
        save(conn, month, now, charges)
        collected.append((month, charges))
    return collected


def _with_retries(attempt: Callable[[], list[Charge]], sleep) -> list[Charge]:
    for wait in RETRY_WAITS:
        try:
            return attempt()
        except FetchError:
            sleep(wait)
    return attempt()


# --- Costs -----------------------------------------------------------------------------------


def costs(conn: sqlite3.Connection) -> list[Cost]:
    """The differences between Scaleway's counts, oldest first. Every month starts at zero."""
    months = [Month.parse(row[0]) for row in
              conn.execute("SELECT DISTINCT month FROM scaleway_fetches ORDER BY month")]
    return [cost for month in months for cost in _month_costs(month, _counts(conn, month))]


def _counts(conn: sqlite3.Connection, month: Month) -> dict[datetime, dict[tuple, Charge]]:
    """The totals per count, by time. Fetches of the same count are one (the last one wins), and so
    are all counts after the month's end: they settle its last hours."""
    counts: dict[datetime, dict[tuple, Charge]] = {}
    fetches = conn.execute("SELECT id, updated_at FROM scaleway_fetches WHERE month = ? "
                           "AND updated_at IS NOT NULL ORDER BY updated_at, fetched_at",
                           (str(month),)).fetchall()
    for fetched in fetches:
        rows = conn.execute("SELECT * FROM scaleway_charges WHERE fetch_id = ?", (fetched["id"],))
        charges = [Charge(r["resource_id"], r["resource_name"], r["project_name"], r["sku"],
                          r["currency"], r["nanos"], db.from_text(r["updated_at"])) for r in rows]
        counted_at = min(db.from_text(fetched["updated_at"]), month.end)
        counts[counted_at] = {c.key: c for c in charges}
    return counts


def _month_costs(month: Month, counts: dict[datetime, dict[tuple, Charge]]) -> list[Cost]:
    result = []
    start, totals = month.start, {}
    for end, charges in counts.items():
        for key, c in charges.items():
            result.append(Cost(start, end, c.resource_id, c.resource_name, c.project_name, c.sku,
                               c.currency, c.nanos - totals.get(key, 0)))
        # A resource missing from one answer keeps its total, or it would count twice later.
        totals |= {key: c.nanos for key, c in charges.items()}
        start = end
    return result
