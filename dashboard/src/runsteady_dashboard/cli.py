"""`dashboard collect` (hourly, by launchd) and `dashboard costs` (what it has so far)."""

import argparse
import sys
from datetime import UTC, datetime
from itertools import groupby
from pathlib import Path

from . import db, scaleway


def amount(nanos: int, currency: str) -> str:
    return f"{nanos / 1e9:.6f} {currency}"


def collect(conn) -> None:
    now = datetime.now(UTC)
    for month, charges in scaleway.collect(conn, now):
        counted = max((c.updated_at for c in charges), default=None)
        total = sum(c.nanos for c in charges)
        currency = "/".join(sorted({c.currency for c in charges})) or "EUR"
        print(f"{now:%Y-%m-%dT%H:%M:%SZ} scaleway {month}: {amount(total, currency)}, "
              f"counted {f'{counted:%Y-%m-%dT%H:%M:%SZ}' if counted else 'nothing yet'}")


def costs(conn) -> None:
    """One line per count by Scaleway: from, to (local time), cost."""
    for (start, end, currency), group in groupby(
            scaleway.costs(conn), key=lambda c: (c.start, c.end, c.currency)):
        print(f"{start.astimezone():%Y-%m-%d %H:%M}  {end.astimezone():%Y-%m-%d %H:%M}  "
              f"{amount(sum(c.nanos for c in group), currency)}")


COMMANDS = {"collect": collect, "costs": costs}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="dashboard", description=__doc__)
    parser.add_argument("--db", type=Path, default=db.DEFAULT_PATH)
    parser.add_argument("command", choices=COMMANDS)
    args = parser.parse_args(argv)
    conn = db.connect(args.db)
    try:
        COMMANDS[args.command](conn)
    except scaleway.FetchError as e:
        print(f"{datetime.now(UTC):%Y-%m-%dT%H:%M:%SZ} failed: {e}", file=sys.stderr)
        return 1
    finally:
        conn.close()
    return 0
