# Run Steady server

Serverless backend on Scaleway Functions, region `fr-par` (Paris; Serverless SQL Database is only offered there), Python 3.12, managed with `uv`.
Plan and requirements: [LAUNCH.md](../LAUNCH.md) C1 (coach proxy), K2–K5 (check-in push relay), A1–A2 (App Attest, entitlement).

## Layout

```
src/runsteady_server/
  http.py            event/response helpers, routing on (method, path)
  auth.py            deny by default; install secret / App Attest later
  coach_proxy/       LLM proxy, key only on the server
  push_relay/        APNs "check-in waiting" push + reminder (CRON); apns.py (ES256 JWT, HTTP/2), store.py
  api.py             the one HTTP function: merges every service's ROUTES (api.runsteady.irlabs.nl)
entrypoints/         zip-root modules Scaleway points its handlers at
tests/               pytest
scripts/serve.py     run one function locally (Scaleway runtime emulation)
scripts/migrate.py   apply schema.sql (deploy/deploy runs it with the deploy key)
schema.sql           Postgres schema, idempotent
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
