# Deploy

Scaleway, region `fr-par` (Paris; Serverless SQL Database is only offered there), two namespaces `runsteady-dev` and `runsteady-prod`.
## Deploy (K0c)

```bash
cp deploy/env.example deploy/dev.env     # once; fill in, gitignored
deploy/deploy dev                        # from server/; --no-package to skip the zip build
```

Run it in your own terminal (Claude's sandboxed shell can't read `~/.config/scw`). It finds everything by name, creates what's missing and updates the rest, so a rerun is safe. A full run takes a few minutes (mostly the function builds). At the end it prints the api URL and calls `/health` (also on `API_HOSTNAME`, if set). If `/health` isn't OK it stops with an error (503: `cryptography` doesn't load or can't encrypt, so no pushes or no reports), but the new version is live by then: fix it or deploy the last good commit.

Per environment (`runsteady-<env>`):

| Resource | Settings |
|---|---|
| Serverless SQL Database `runsteady-<env>` | CPU 0–1 (idle costs storage only) |
| Bucket `runsteady-<env>-due` | due markers (`push_relay/due.py`), empty objects, private |
| Bucket `runsteady-reports` (both environments) | diagnostics reports (`reports/`), private, objects expire after 180 days (lifecycle rule, set at every deploy); only when `reports/public_key.txt` exists |
| Namespace `runsteady-<env>` | env: `RUNSTEADY_ENV`, `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_TOPIC`, `DUE_BUCKET`; secret env: `APNS_KEY_P8` (base64 of the .p8), `DATABASE_URL` (once `DB_APP_*` is set), `S3_ACCESS_KEY`/`S3_SECRET_KEY` (once `DB_APP_ACCESS_KEY` is set), `ANTHROPIC_API_KEY` (once set) |
| Function `api` | `api.handle`, public, scale 0–5 (an instance handles one request at a time, so a slow coach reply would hold up run uploads: PX9), 512 MB (more CPU for cold starts), 90 s (cold calls passed 30 s: 504); all HTTP routes (coach proxy + push relay); custom domain `API_HOSTNAME` |
| Function `push-cron` | `api.handle_cron`, private, scale 0–1, 256 MB, 90 s; cron `reminders` every 5 min with due markers, hourly without |

All functions come from one `dist/functions.zip` (`scripts/package`), runtime `python312`. One HTTP function because Scaleway binds a custom domain to a single function; services only export `ROUTES`, merged in `runsteady_server/api.py`. The script deletes the old `push-relay` function (before O5) if it still exists.

Secrets: Scaleway's secret environment variables on the namespace (encrypted, set by the script), not Secret Manager. Locally they come from `server/.env` (APNs) and `deploy/<env>.env` (DB key, hostname, the coach's Claude key), both gitignored. The deploy script doesn't delete a secret it no longer sends: remove that in the console (as done with `RUNSTEADY_SPIKE_TOKEN` and `REPORTS_KEY`, 2026-12-23).

**Schema**: every run applies the migrations in `migrations/` that haven't run yet (`scripts/migrate.py`, recorded in `schema_migrations`) with the deploy key, before the functions. A schema change is a new `NNN_name.sql`, never an edit of one that ran.

**DB access**: the functions log in with their own IAM application `runsteady-db` (create by hand, the deploy key can't manage IAM): policy on project `runsteady` with `ServerlessSQLDatabaseDataReadWrite` (Postgres role `role_readwrite`), an API key, its application id and secret into `deploy/<env>.env`. Schema changes run with the deploy key, not from the functions (K3a): Postgres user = application id of `runsteady-deploy` (`8ffd380f-c8e5-41ae-ba79-e8858c0d36d5`, not secret; the key can't look it up itself), password = `scw -p runsteady config get secret-key`. Checked 2026-12-13: it logs in as `role_admin` and may `CREATE TABLE`; `runsteady-db` is refused (permission denied for schema public).

**Cost: due markers** (2026-12-14). Serverless SQL bills ~€0.12/h per vCPU while awake, and it stays awake 5 min after each query. A CRON querying it every 5 min kept it awake all day (€2.58 the first day, ~€85/month). Now the CRON lists the bucket first (Object Storage requests are free) and opens the database only when a marker is due, plus once a day at 03:00 UTC (`DAILY_HOUR`). Setup, once by hand: give `runsteady-db` Object Storage rights on project `runsteady` (read, write, delete objects), set its API key's preferred Object Storage project to `runsteady` (S3 requests go to that project), put the key's access key (SCW…) in `DB_APP_ACCESS_KEY`. The deploy key needs Object Storage rights too, to create the bucket. Without `DB_APP_ACCESS_KEY` the functions get no markers and the CRON runs hourly.

**Diagnostics reports** (DR4, DR12): the server has only a public key. Once, from `server/`: `scripts/reports new-key`. It writes the private key to `~/.config/runsteady/reports-<key id>.key` (copy it to the password manager; never into an env file) and the public one to `src/runsteady_server/reports/public_key.txt` (commit it; dev and prod share it). Then deploy. The `runsteady-db` key needs read, write and delete on objects (it has that for the due markers). The function encrypts every report itself, because Scaleway doesn't by default: its docs list both SSE-ONE (Scaleway's keys) and SSE-C (your key with every request) as off unless you turn them on, and neither covers objects stored before that ([FAQ](https://www.scaleway.com/en/docs/object-storage/faq/), [SSE-C](https://www.scaleway.com/en/docs/object-storage/api-cli/enable-sse-c/), read 2026-12-21). SSE-ONE could go on top; nothing depends on it.

**Coach** (PX): once per environment, by hand:
1. [Claude Console](https://platform.claude.com): a workspace for the proxy only, with a monthly spend limit (Spend limits → Workspace limits). That is the backstop; the server's own limit is $1 a day (`scripts/coach-settings`).
2. An API key in that workspace, into `deploy/<env>.env` as `ANTHROPIC_API_KEY`. Used by nothing else, so its cost is the coach's.
3. `deploy/deploy <env>`. Without the key every check-in goes without AI.
4. Allow your own phone, then the testers: [server/README.md](../README.md), "Coach".

**Custom domain** (O5): `api.runsteady.irlabs.nl`, for now on dev (`API_HOSTNAME` in `deploy/dev.env`), moves to prod with K3f. The function then carries exactly that hostname; bindings for other names are removed.
1. Deploy once: the script prints the CNAME target (the api function's `…functions.fnc.fr-par.scw.cloud` name).
2. Intention panel → Instellingen → DNS beheer: `api.runsteady` · CNAME · that target.
3. Rerun `deploy/deploy dev --no-package`: it checks the CNAME, binds the hostname, and Scaleway issues the TLS certificate (status shows `pending` until then).

To move it to prod: empty `API_HOSTNAME` in `dev.env`, rerun dev, set it in `prod.env`, point the CNAME at the prod api function, rerun prod. The app keeps the same URL.

## Production (K3f)

Same script, `deploy/deploy prod`. Checklist, in your own terminal:

1. `cp deploy/env.example deploy/prod.env`: the same `DB_APP_ID` / `DB_APP_SECRET` as dev (the `runsteady-db` policy covers the whole project), `API_HOSTNAME` empty for now.
2. `deploy/deploy prod`: creates database, namespace (`RUNSTEADY_ENV=prod`), functions and the CRON. Note the api function's own `…functions.fnc.fr-par.scw.cloud` name it prints; `/health` must answer there.
   The coach: its own key and allowlist for prod ("Coach" above; `scripts/coach-allow --env prod`). Phones keep their coach id, but the prod list starts empty.
3. Move the hostname: in `dev.env` empty `API_HOSTNAME`, run `deploy/deploy dev --no-package` (unbinds it). Intention panel → DNS: `api.runsteady` CNAME → the prod name from step 2. In `prod.env` set `API_HOSTNAME=api.runsteady.irlabs.nl`, rerun `deploy/deploy prod --no-package` (binds it; the certificate takes a few minutes). The apps keep the same URL; dev stays reachable on its own Scaleway name (`Shared/RelayConfig.plist` to point a build at it).
4. Check: `curl https://api.runsteady.irlabs.nl/health`; `POST /run-ended` without credentials → `401`.
5. Logs: `scripts/logs --env prod`, or Cockpit → Logs, the `runsteady-prod` functions (lines `register`, `run-ended`, `push`, `reminder`, `cron`, `rate-limit`, and `error` for a crash). They hold shortened ids and times only.
6. Cost: the billing alert (K0a, €10/month, 50% and 100%) covers prod too. Expected: idle ≈ storage only; each run wakes the database a few times (≥5 min each, ~€0.03–0.04 per run), capped at ~€85/month when it never sleeps. Check `DB_APP_ACCESS_KEY` is in `prod.env` (due markers), or the CRON falls back to hourly.

Both APNs environments go through prod: each install says `sandbox` (Xcode / `scripts/deploy` builds) or `production` (TestFlight, App Store) when it registers.

## One-time account setup (K0a)

Done by hand in the [console](https://console.scaleway.com). Menu names may have moved.

1. **Account**: register as a business account for I R Labs (KvK, VAT). Add a payment method. Turn on MFA.
2. **Project** `runsteady` (Organization → Projects → Create Project). Everything below lives in it.
3. **Billing alert** (Billing → Consumption → Billing alerts): monthly budget €10, alerts at 50% and 100%, by email. Alerts only warn; Scaleway has no hard spending cap.
4. **Region**: Serverless SQL Database is only offered in Paris (checked 2026-12-13), so the whole backend lives in `fr-par`.
5. **IAM application** `runsteady-deploy` (IAM → Applications) with a policy scoped to project `runsteady`:
   Functions full access, Serverless SQL Database full access, Secret Manager full access, Object Storage full access (the due-markers bucket), Cockpit/Observability read-only (logs).
   Plus a second rule scoped to the **Organization**: `ProjectReadOnly`. Without it `scw init` can't list projects and quits without saving the config.
   Generate an API key for it, preferred project `runsteady`. The secret key is shown once: keep it in your password manager, never in this repo.
6. **CLI**: `brew install scw`, then in your own terminal `scw -p runsteady init`: paste the access and secret key, region `fr-par`, zone `fr-par-1`, project `runsteady`. Config goes to `~/.config/scw/config.yaml` (Claude's sandboxed shell can't read it; run `scw` commands outside the sandbox).
7. **Check**: each of these lists (empty is fine) without "insufficient permissions":
   `scw -p runsteady function namespace list`, `sdb-sql database list`, `secret secret list`, `cockpit data-source list`, all with `region=fr-par`. `secret secret list` also needs `project-id=…`: without it, it lists organization-wide and is refused (the policy is project-scoped).

## Logs (DA6)

`scripts/logs [text] [--since 6h] [--function api|push-cron] [--env dev|prod] [--all]`, from `server/`. Cockpit keeps logs 7 days.

It needs a Cockpit token, once per Mac: console → Cockpit → Tokens, region Paris, only **Query → Logs** (and **Metrics**, for the rest of DA6). It can read, not change anything. The deploy key can't read log lines (403). Save it in the Keychain (asks for the token, shows nothing):

```bash
security add-generic-password -U -s runsteady-cockpit-read -a runsteady -w
```

## APNs key (K0b)

1. Developer portal → Identifiers → `nl.irlabs.runsteady`: Push Notifications on (no certificates: token auth). The watch App ID needs no push.
2. Keys → + → "Apple Push Notifications service (APNs)", Sandbox & Production. Download the .p8 (once only).
3. Keep it at `~/.config/runsteady/AuthKey_<key id>.p8` (folder 700, file 600) plus a copy in the password manager. Never in the repo (`*.p8` is gitignored).
4. `server/.env`: `APNS_KEY_ID`, `APNS_TEAM_ID=C9RNNUMNBG`, `APNS_KEY_PATH`, `APNS_TOPIC=nl.irlabs.runsteady`. Deployed: `deploy/deploy` puts it into the namespace as secret `APNS_KEY_P8` (base64).
5. Check: an alert push to the sandbox with a made-up device token answers `400 BadDeviceToken` (key, team and topic accepted); `403 InvalidProviderToken` means a wrong key id or team.

Key in use: `J26MFNYKB5` (created 2026-12-13).

