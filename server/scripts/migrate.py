"""Apply the migrations in server/migrations/ to the database in DATABASE_URL (an admin login, see
deploy/README.md).

    DATABASE_URL=postgres://user:pass@host:5432/db uv run scripts/migrate.py

deploy/deploy runs it with the deploy key. Files run in name order (001_…, 002_…), each once and in
its own transaction; table schema_migrations records which ran. Never edit a migration that ran
somewhere: add the next one. Statements are split on ';' (no ';' inside a statement or comment).
"""

import os
import sys
from pathlib import Path

from runsteady_server.store import connect

MIGRATIONS = Path(__file__).resolve().parent.parent / "migrations"


def statements(sql: str) -> list[str]:
    lines = [line.split("--", 1)[0] for line in sql.splitlines()]
    return [s.strip() for s in "\n".join(lines).split(";") if s.strip()]


def migrate(conn, folder: Path = MIGRATIONS) -> list[str]:
    """Applies what hasn't run yet; returns the names it applied."""
    conn.run("CREATE TABLE IF NOT EXISTS schema_migrations ("
             "name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())")
    done = {row[0] for row in conn.run("SELECT name FROM schema_migrations")}
    applied = []
    for path in sorted(folder.glob("*.sql")):
        if path.name in done:
            continue
        conn.run("START TRANSACTION")
        try:
            for statement in statements(path.read_text()):
                conn.run(statement)
            conn.run("INSERT INTO schema_migrations (name) VALUES (:n)", n=path.name)
            conn.run("COMMIT")
        except Exception:
            conn.run("ROLLBACK")
            raise
        print("▸ migration", path.name, file=sys.stderr)
        applied.append(path.name)
    if not applied:
        print("▸ schema up to date", file=sys.stderr)
    return applied


def main() -> None:
    url = os.environ.get("DATABASE_URL") or sys.exit("DATABASE_URL missing")
    conn = connect(url)
    try:
        migrate(conn)
    finally:
        conn.close()


if __name__ == "__main__":
    main()
