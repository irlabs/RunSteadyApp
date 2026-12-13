"""Apply schema.sql to the database in DATABASE_URL (an admin login, see deploy/README.md).

    DATABASE_URL=postgres://user:pass@host:5432/db uv run scripts/migrate.py

deploy/deploy runs it with the deploy key. Statements are idempotent and split on ';'.
"""

import os
import sys
from pathlib import Path

from runsteady_server.push_relay.store import connect

SCHEMA = Path(__file__).resolve().parent.parent / "schema.sql"


def statements(sql: str) -> list[str]:
    lines = [line for line in sql.splitlines() if not line.lstrip().startswith("--")]
    return [s.strip() for s in "\n".join(lines).split(";") if s.strip()]


def main() -> None:
    url = os.environ.get("DATABASE_URL") or sys.exit("DATABASE_URL missing")
    conn = connect(url)
    try:
        for statement in statements(SCHEMA.read_text()):
            conn.run(statement)
            print("▸", statement.splitlines()[0], file=sys.stderr)
    finally:
        conn.close()


if __name__ == "__main__":
    main()
