# Run Steady server

Serverless backend on Scaleway Functions, region `fr-par` (Paris; Serverless SQL Database is only offered there), Python 3.12, managed with `uv`.
Plan and requirements: [LAUNCH.md](../LAUNCH.md) C1 (coach proxy), K2–K5 (check-in push relay), A1–A2 (App Attest, entitlement).

## Layout

```
src/runsteady_server/
  http.py            event/response helpers, routing on (method, path)
  auth.py            deny by default: install id + secret (K3b); App Attest later (A1)
  ratelimit.py       per install + global caps, counted in the database
  store.py           installs, runs, rate limit and usage counters (Postgres; memory for tests/local)
  usage.py           usage counts per hour, app version and event (DA3), no ids
  coach_proxy/       LLM proxy, key only on the server
  push_relay/        APNs "check-in waiting" push + reminder (CRON); apns.py (ES256 JWT, HTTP/2);
                     due.py (markers in Object Storage so the CRON skips an idle database)
  reports/           diagnostics reports (DR): handler, AES-GCM (crypto.py), bucket, pull
  s3.py              minimal S3 client (SigV4 by hand, httpx) for Object Storage
  api.py             the one HTTP function: merges every service's ROUTES (api.runsteady.irlabs.nl)
entrypoints/         zip-root modules Scaleway points its handlers at
tests/               pytest
scripts/serve.py     run one function locally (Scaleway runtime emulation)
scripts/reports      `pull`: download and decrypt diagnostics reports into ../reports (gitignored)
scripts/logs         the functions' log lines from Cockpit, e.g. `scripts/logs 'push|reminder' --since 6h`
scripts/migrate.py   apply new migrations (deploy/deploy runs it with the deploy key)
migrations/          Postgres schema, NNN_name.sql, each applied once (table schema_migrations)
scripts/package      build dist/functions.zip
deploy/              deploy script (scw CLI) + Scaleway/APNs setup, see deploy/README.md
```

## Develop

```bash
cd server
uv sync                                   # venv + dev deps
cp .env.example .env                      # local settings, gitignored
uv run pytest                             # Postgres store too: TEST_DATABASE_URL=postgres://you@localhost/runsteady_test?sslmode=disable
uv run scripts/serve.py                   # api on http://localhost:8080
curl localhost:8080/health
scripts/package                           # dist/functions.zip
```

## Relay API (K3)

Every request: `X-Install-Id: <uuid>` and `Authorization: Bearer <install secret>` (the phone makes both, the watch gets them from the phone). JSON bodies, times ISO 8601 with a zone. `X-App-Version: <version>+<build>` (DA2) is optional: without it, or malformed, the request counts as `unknown`.

| Route | Caller | Body | Effect |
|---|---|---|---|
| `POST /register` | phone | `device_token`, `environment` (`sandbox`/`production`) | creates the install on first use (trust on first use), stores the token |
| `POST /run-ended` | watch | `run_id`, `ended_at`, `remind_at`? | push right away (collapse id = run id) unless the phone already has the run; reminder at `remind_at` |
| `POST /run-received` | phone | `run_id` | no push for it any more, reminder dropped |
| CRON `push-cron` | every 5 min | | due reminders (collapse id `reminder-<run id>`), purge: runs after 24 h, installs idle 90 days, usage counts after 400 days. Opens the database only when a due marker in Object Storage says so, and daily at 03:00 UTC (cost, `push_relay/due.py`) |

401: unknown install or wrong secret. 429: rate limit (`ratelimit.py`). Local runs (`scripts/serve.py`) use the memory store: the app registers itself as usual.

## Usage counts (DA3)

Table `usage_counts`: hour, app version, event, count. For the dashboard (`../dashboard`, DA5), which keeps them for good. Events and when they count: [usage.py](src/runsteady_server/usage.py).

## Diagnostics reports API (DR4)

Opt-in from the phone (Phase DR), same install credentials. The reporter id is a separate random id, so reports and push data share no key; no log line has both.

| Route | Body | Effect |
|---|---|---|
| `PUT /reports/<session-id>` | `schema_version`, `reporter_id`, `session_id`, `day`, `gzip` (base64 of the gzipped JSON) | stores `reports/<reporter-id>/<day>-<session-id>.json`; again = overwrite |
| `PUT /reports/<session-id>/feedback` | the same plus `created_at` (`yyyymmddThhmmssZ`) | stores `reports/<reporter-id>/feedback/<session-id>-<created_at>.json`, log line `feedback reporter=… session=…` |
| `DELETE /reports` | header `X-Reporter-Id` | deletes everything under that id |

Only the envelope is checked; the content is encrypted with a public key (HPKE, [crypto.py](src/runsteady_server/reports/crypto.py)) and stored as is; the server can't read it back. 413: over 1 MB gzipped. 422: bad envelope. 503: no bucket or no `public_key.txt`. The phone marks a report refused with 4xx as rejected, except 401/403/404/405/408/429, which it retries like a 5xx.

Reading them:

```bash
scripts/reports pull                      # --env prod | local; into ../reports, one folder per reporter
cd ../RunSteadyKit && REPORTS_DIR=$PWD/../reports swift test --filter ReportReplayFiles
```

`pull` needs the private key, `~/.config/runsteady/reports-<key id>.key` (on another Mac: from the password manager). It names files that are gone on the server (opt-out, 180 days); `--prune` deletes them here too. Do that: the runner was told that opting out deletes everything.

Locally: `REPORTS_DIR` in `.env` (see `.env.example`), `scripts/serve.py`, then `scripts/reports pull --env local`. The memory store forgets installs when `serve.py` restarts: the phone's uploads then get 401 and wait until it registers again.
