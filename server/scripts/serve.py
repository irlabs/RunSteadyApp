"""Run the api function locally with Scaleway's runtime emulation.

    uv run scripts/serve.py                    # http://localhost:8080
    uv run scripts/serve.py --port 8081

Reads server/.env (gitignored) into the environment first.
Coach without a key: COACH_PROVIDER=scripted, and COACH_ALLOW=<coach id> (README, "Coach").
Simulator reaches it at localhost; a real device at this Mac's LAN IP.
"""

import argparse
import os
import uuid
from datetime import UTC, datetime
from pathlib import Path

from scaleway_functions_python import local

from runsteady_server.api import handle
from runsteady_server.env import load_env
from runsteady_server.store import store_from_env


def allow_coaches() -> None:
    """COACH_ALLOW: coach ids (comma separated) for the memory store, which starts empty every time.
    With a DATABASE_URL: scripts/coach-allow --env local."""
    if not os.environ.get("DATABASE_URL"):
        for coach_id in filter(None, os.environ.get("COACH_ALLOW", "").split(",")):
            store_from_env().allow_coach(str(uuid.UUID(coach_id.strip())), "COACH_ALLOW",
                                         datetime.now(UTC))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8080)
    args = parser.parse_args()
    load_env(Path(__file__).resolve().parent.parent / ".env")
    allow_coaches()
    local.serve_handler(handle, port=args.port)


if __name__ == "__main__":
    main()
