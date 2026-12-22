"""The dashboard's SQLite file, `dashboard/data/dashboard.db` (gitignored). Rows are kept for good.
Times are UTC text of one fixed width, so they sort as text."""

import sqlite3
from datetime import UTC, datetime
from pathlib import Path

DEFAULT_PATH = Path(__file__).resolve().parents[2] / "data" / "dashboard.db"

SCHEMA = """
-- One row per answer from Scaleway, also when it was empty (a month without charges yet).
-- updated_at: when Scaleway last counted, the same in many answers in a row.
CREATE TABLE IF NOT EXISTS scaleway_fetches (
    id         INTEGER PRIMARY KEY,
    month      TEXT NOT NULL,       -- 2026-12
    fetched_at TEXT NOT NULL,
    updated_at TEXT                 -- the newest of its charges; NULL when empty
);
-- What each resource had cost that month up to then, per SKU.
CREATE TABLE IF NOT EXISTS scaleway_charges (
    fetch_id      INTEGER NOT NULL REFERENCES scaleway_fetches ON DELETE CASCADE,
    resource_id   TEXT NOT NULL,
    resource_name TEXT NOT NULL,
    project_name  TEXT NOT NULL,
    sku           TEXT NOT NULL,
    currency      TEXT NOT NULL,
    nanos         INTEGER NOT NULL, -- billionths, never a float
    updated_at    TEXT NOT NULL,
    PRIMARY KEY (fetch_id, resource_id, sku, currency)
);
"""


def connect(path: Path = DEFAULT_PATH) -> sqlite3.Connection:
    path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(path)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    conn.executescript(SCHEMA)
    return conn


def to_text(t: datetime) -> str:
    return t.astimezone(UTC).isoformat(timespec="microseconds")


def from_text(text: str) -> datetime:
    return datetime.fromisoformat(text)
