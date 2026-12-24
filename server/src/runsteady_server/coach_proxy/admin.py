"""`scripts/coach-allow` and `scripts/coach-settings`, on the laptop: who gets the coach, the off switch
and the limits. They take effect on the next request, without a deploy.

    scripts/coach-allow add <coach id> "Anna, iPhone 15"
    scripts/coach-allow remove <coach id>
    scripts/coach-allow list
    scripts/coach-settings                       # the limits, and what today cost
    scripts/coach-settings enabled off           # the off switch
    scripts/coach-settings daily_usd 2.50
    scripts/coach-settings daily_usd default

--env dev (default) or prod: the database of that environment, with the functions' own login from
deploy/<env>.env and the endpoint from the scw CLI (profile runsteady). --env local: DATABASE_URL.
"""

import argparse
import json
import os
import subprocess
import sys
import uuid
from datetime import UTC, datetime
from pathlib import Path

from ..env import load_env
from ..store import PostgresStore, RelayStore
from . import limits

SERVER = Path(__file__).resolve().parents[3]


def database_url(env: str) -> str:
    """Or a SystemExit that says what's missing."""
    if env == "local":
        return os.environ.get("DATABASE_URL") or sys.exit("DATABASE_URL missing")
    load_env(SERVER / "deploy" / f"{env}.env")
    user, secret = os.environ.get("DB_APP_ID"), os.environ.get("DB_APP_SECRET")
    if not (user and secret):
        sys.exit(f"DB_APP_ID or DB_APP_SECRET missing in deploy/{env}.env")
    listed = subprocess.run(
        ["scw", "-p", "runsteady", "-o", "json", "sdb-sql", "database", "list", "region=fr-par"],
        capture_output=True, text=True, check=False)
    if listed.returncode != 0:
        sys.exit(f"scw: {listed.stderr.strip() or 'failed'}")
    endpoint = next((d["endpoint"] for d in json.loads(listed.stdout)
                     if d["name"] == f"runsteady-{env}"), None)
    if endpoint is None:
        sys.exit(f"no database runsteady-{env}")
    return endpoint.replace("postgres://", f"postgres://{user}:{secret}@", 1)


def allow(store: RelayStore, args: argparse.Namespace, now: datetime) -> int:
    if args.command == "list":
        for row in store.allowed_coaches():
            known = "" if store.coach_secret_hash(row.coach_id) else "  (never seen, or idle 90 days)"
            print(f"{row.coach_id}  {row.added_at:%Y-%m-%d}  {row.note}{known}")
        return 0
    try:
        coach_id = str(uuid.UUID(args.coach_id or ""))
    except ValueError:
        print("Needs a coach id: the app's Diagnostics screen shows it.", file=sys.stderr)
        return 1
    if args.command == "remove":
        gone = store.disallow_coach(coach_id)
        print("removed" if gone else "was not on the list", coach_id)
        return 0 if gone else 1
    if not args.note:
        print("Needs a note: who is it?", file=sys.stderr)
        return 1
    store.allow_coach(coach_id, args.note, now)
    print("allowed", coach_id, args.note)
    return 0


def change_settings(store: RelayStore, args: argparse.Namespace, now: datetime) -> int:
    if args.key:
        try:
            if args.value is None:
                raise ValueError(f"{args.key} needs a value, or: default")
            if args.key not in limits.KEYS or args.value != "default":
                limits.parse(args.key, args.value)
        except ValueError as e:
            print(e, file=sys.stderr)
            return 1
        store.set_coach_setting(args.key, None if args.value == "default" else args.value, now)
    current, changed = limits.settings(store), store.coach_settings()
    for key in limits.KEYS:
        value = getattr(current, key)
        text = ("on" if value else "off") if key == "enabled" else value
        print(f"{key:<22} {text}{'' if key in changed else '  (default)'}")
    midnight = now.replace(hour=0, minute=0, second=0, microsecond=0)
    spent = store.coach_use(str(uuid.UUID(int=0)), None, midnight).spent_usd
    print(f"{'spent today (UTC)':<22} ${spent:.4f}")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="scripts/")
    tools = parser.add_subparsers(dest="tool", required=True)
    allowing = tools.add_parser("coach-allow")
    allowing.add_argument("command", choices=["add", "remove", "list"])
    allowing.add_argument("coach_id", nargs="?")
    allowing.add_argument("note", nargs="?")
    setting = tools.add_parser("coach-settings")
    setting.add_argument("key", nargs="?")
    setting.add_argument("value", nargs="?")
    for tool in (allowing, setting):
        tool.add_argument("--env", default="dev", choices=["dev", "prod", "local"])
    args = parser.parse_args(argv)
    store = PostgresStore(database_url(args.env))
    try:
        run = allow if args.tool == "coach-allow" else change_settings
        return run(store, args, datetime.now(UTC))
    finally:
        store.close()


if __name__ == "__main__":
    sys.exit(main())
