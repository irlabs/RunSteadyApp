"""Run the api function locally with Scaleway's runtime emulation.

    uv run scripts/serve.py                    # http://localhost:8080
    uv run scripts/serve.py --port 8081

Reads server/.env (gitignored) into the environment first.
Simulator reaches it at localhost; a real device at this Mac's LAN IP.
"""

import argparse
import os
from pathlib import Path

from scaleway_functions_python import local

from runsteady_server.api import handle


def load_env(path: Path) -> None:
    if not path.exists():
        return
    for line in path.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            key, value = line.split("=", 1)
            os.environ.setdefault(key.strip(), value.strip())


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8080)
    args = parser.parse_args()
    load_env(Path(__file__).resolve().parent.parent / ".env")
    local.serve_handler(handle, port=args.port)


if __name__ == "__main__":
    main()
