"""`scripts/logs`: the functions' own log lines from Scaleway Cockpit (Loki), on Dirk's laptop. Read only.

    scripts/logs                          # the last hour, all functions of dev
    scripts/logs 'run=a009492c' --since 6h
    scripts/logs 'status=[45]' --since 7d --function api
    scripts/logs --all                    # with Scaleway's and the web server's own lines

Without --all, the web server's line of a crashed request (500) does show. An answer we give on
purpose, 401 or 503 too, is a 200 there: Scaleway unwraps our answer after that line. The database's
log isn't here (Grafana: resource_name="runsteady-dev").

The token (Cockpit → Tokens, only the scopes to query logs and metrics) is in the Keychain.
"""

import argparse
import json
import re
import subprocess
import sys
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

import httpx

# Data source "Scaleway Logs" of project runsteady (`scw cockpit data-source list`). Not secret.
LOKI = "https://ef53311f-59d3-4f9e-90ed-e4e5d05e0881.logs.cockpit.fr-par.scw.cloud"
KEYCHAIN = ("-s", "runsteady-cockpit-read", "-a", "runsteady")
FUNCTIONS = ("api", "push-cron")
RETENTION = timedelta(days=7)

# Scaleway makes our `push run=…` into "DEBUG - push run=… source=user stream=stdout".
_WRAPPED = re.compile(r"(?:(?P<level>[A-Z]+) +- )?(?P<text>.*?)(?: source=\w+ stream=\w+)?", re.DOTALL)
# Matched on the raw line, where quotes are escaped.
_NOISE = (
    "source=core",  # Scaleway: "Function Triggered"
    r"HTTP/1\.[01]\W+[1-4]\d\d ",  # the web server's line per request, unless it crashed
    r"\] \[INFO\] ",  # the web server starting and stopping
)
_UNITS = {"m": "minutes", "h": "hours", "d": "days"}


class LogsError(Exception):
    pass


@dataclass(frozen=True)
class Line:
    ns: int
    function: str
    text: str

    def __str__(self) -> str:
        at = datetime.fromtimestamp(self.ns / 1e9).astimezone()
        return f"{at:%m-%d %H:%M:%S}  {self.function:<9}  {self.text}"


def duration(text: str) -> timedelta:
    match = re.fullmatch(r"(\d+)([mhd])", text, re.ASCII)
    if not match or not timedelta() < (d := timedelta(**{_UNITS[match[2]]: int(match[1])})) <= RETENTION:
        raise ValueError("like 90m, 6h or 2d, at most 7d (Cockpit keeps no more)")
    return d


def _quote(text: str) -> str:
    return json.dumps(text, ensure_ascii=False)


def logql(env: str, function: str | None, text: str | None, *, everything: bool = False) -> str:
    """`text` is a regular expression. It's matched on the message only: the raw line also holds the
    instance's name, so "push" would find every line of push-cron."""
    name = f"runsteady-?{env}.*" + (f"-{function}" if function else "")
    query = f'{{resource_type="serverless_function", resource_name=~{_quote(name)}}}'
    if not everything:
        query += f" !~ {_quote('|'.join(_NOISE))}"
    query += ' | json message="message" | line_format "{{.message}}" | drop message'
    return query + (f" |~ {_quote(text)}" if text else "")


def clean(raw: str) -> str:
    match = _WRAPPED.fullmatch(raw)
    level, text = match["level"], match["text"]
    if level not in (None, "DEBUG", "INFO"):
        text = f"{level} - {text}"
    # A request can put anything in a log line: no control codes to the terminal.
    return "".join(c if c.isprintable() or c == "\t" else "\ufffd" for c in text)


def fetch(client: httpx.Client, token: str, query: str, start: datetime, limit: int) -> list[Line]:
    """The newest `limit` lines since `start`, oldest first."""
    response = client.get(f"{LOKI}/loki/api/v1/query_range", headers={"X-Token": token}, params={
        "query": query, "start": int(start.timestamp()) * 10**9, "limit": limit,
        "direction": "backward"})
    if response.status_code in (401, 403):
        raise LogsError(f"Cockpit refused the token ({response.status_code}): revoked, or without "
                        "the scope to query logs?")
    if response.status_code != 200:
        raise LogsError(f"Cockpit answered {response.status_code}: {clean(response.text[:300])}")
    lines = []
    for stream in response.json()["data"]["result"]:
        name = stream["stream"].get("resource_name", "?")
        function = next((f for f in FUNCTIONS if name.endswith(f"-{f}")), name)
        lines += [Line(int(ns), function, clean(raw)) for ns, raw in stream["values"]]
    return sorted(lines, key=lambda line: line.ns)


def token() -> str:
    found = subprocess.run(["/usr/bin/security", "find-generic-password", *KEYCHAIN, "-w"],
                           capture_output=True, text=True, check=False)
    if found.returncode or not found.stdout.strip():
        raise LogsError("no Cockpit token in the Keychain. Save one with:\n"
                        f"  security add-generic-password -U {' '.join(KEYCHAIN)} -w")
    return found.stdout.strip()


def new_client() -> httpx.Client:
    return httpx.Client(timeout=60.0)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="scripts/logs", description="The server's log lines.")
    parser.add_argument("text", nargs="?", help="only lines with this (a regular expression)")
    parser.add_argument("--since", default="1h", help="90m, 6h, 2d; at most 7d (default 1h)")
    parser.add_argument("--function", choices=FUNCTIONS)
    parser.add_argument("--env", choices=("dev", "prod"), default="dev")
    parser.add_argument("--all", action="store_true", help="Scaleway's own lines too")
    parser.add_argument("--limit", type=int, default=1000, help="newest lines (default 1000)")
    args = parser.parse_args(argv)
    try:
        since = duration(args.since)
    except ValueError as e:
        parser.error(f"--since: {e}")
    query = logql(args.env, args.function, args.text, everything=args.all)
    try:
        with new_client() as client:
            lines = fetch(client, token(), query, datetime.now(UTC) - since, args.limit)
    except (LogsError, httpx.HTTPError) as e:
        print(e or type(e).__name__, file=sys.stderr)
        return 1
    for line in lines:
        print(line)
    if not lines:
        print(f"no lines in the last {args.since}", file=sys.stderr)
    elif len(lines) >= args.limit:
        print(f"only the newest {args.limit}: there may be more (--limit)", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
