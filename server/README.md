# Run Steady server

Serverless backend on Scaleway Functions, region `fr-par` (Paris; Serverless SQL Database is only offered there), Python 3.12, managed with `uv`.
Plan and requirements: [LAUNCH.md](../LAUNCH.md) C1 (coach proxy), K2–K5 (check-in push relay), A1–A2 (App Attest, entitlement).

## Layout

```
src/runsteady_server/
  http.py            event/response helpers, routing on (method, path)
  auth.py            deny by default: install id + secret (K3b), coach id + secret (PX2); App Attest later (A1)
  ratelimit.py       per install + global caps, counted in the database
  store.py           installs, runs, rate limit and usage counters (Postgres; memory for tests/local)
  usage.py           usage counts per hour, app version and event (DA3), no ids
  coach_proxy/       the AI coach (PX): handler, prompts (instructions, model, effort, VERSION), prices, limits,
                     provider (Claude, or scripted on the laptop), admin (the two coach-* scripts)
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
scripts/coach-allow  who gets the coach
scripts/coach-settings  the coach's off switch and limits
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

## Coach (PX)

Every request: `X-Coach-Id: <uuid>` and `Authorization: Bearer <coach secret>`, made by the phone at its first launch. Never together with `X-Install-Id` (400): the server must not learn which install chats. The first request with a new id stores a hash of its secret; another secret for that id is a 401, and the app doesn't replace its id then.

| Route | Body | Answer |
|---|---|---|
| `GET /coach/status` | | `available`, `reason`, `version`, `message_chars`. Asked when a check-in opens; also wakes the function and the database |
| `POST /coach` | `purpose` (`wrap-up`, `reply`, `extract`), `check_in_id` (random, one per check-in), `facts`, `messages` (`role` `runner`/`coach`, `text`; the runner's last) | `text` or, for `extract`, `notes`; plus `version` and `model` |

Refusals have a `reason`: `not_allowed`, `off` (403), `daily_limit`, `runner_limit`, `check_in_limit` (429), `too_long` (413), `model_failed` (502). The app's side of this: `RunSteadyKit/Sources/RunSteadyKit/CoachAPI.swift`.

**Instructions** ([prompts.py](src/runsteady_server/coach_proxy/prompts.py)): any change to a text, model or effort is a new `VERSION`; a test compares a fingerprint and fails until you bump it. It reaches every phone at the next deploy. The app only writes the facts, so a new kind of fact needs an app build.

**Call log**: table `coach_calls`, one row per call, failed ones too: time, coach id, check-in id, purpose, version, model, effort, app version, tokens, cost in USD ([prices.py](src/runsteady_server/coach_proxy/prices.py)), duration, outcome. Never text. Kept 90 days.

**Who gets it, limits** (need `deploy/<env>.env` and the `scw` CLI, so your own terminal):

```bash
scripts/coach-allow add <coach id> "Anna, iPhone 15"   # remove <coach id> | list; --env dev (default) | prod
scripts/coach-settings                                 # limits, and what today cost
scripts/coach-settings enabled off                     # off switch; `enabled on` turns it back on
scripts/coach-settings daily_usd 2.50                  # `default` instead of a value: back to the code's
```

They work from the next request, without a deploy. Days are UTC. Calls that run at the same moment can go slightly over a limit: it's checked before the call, the cost is known after it.

**Locally**: `ANTHROPIC_API_KEY` in `.env`, or `COACH_PROVIDER=scripted` for fixed answers without a key (ignored on Scaleway). `COACH_ALLOW=<id>,<id>` is the allowlist while there is no `DATABASE_URL`. With the app: CLAUDE.md, "Coach end to end".

### Giving a tester the coach

1. The tester long-presses the title "Run Steady" on Today. Under **Coach**: Copy, and mails you the id. The id alone gives no access; the secret never leaves the phone.
2. You: `scripts/coach-allow add <id> "<who, which phone>"`.
3. The tester taps **Check again** there: "Coach allowed: Yes".

A new phone has a new id: do it again, and `remove` the old one. Deleting the app and installing it again normally keeps the id (the iOS Keychain survives that, though Apple doesn't promise it).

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
