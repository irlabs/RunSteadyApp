# Deploy

Scaleway, region `fr-par` (Paris; Serverless SQL Database is only offered there), two namespaces `runsteady-dev` and `runsteady-prod`.
## Deploy (K0c)

```bash
cp deploy/env.example deploy/dev.env     # once; fill in, gitignored
deploy/deploy dev                        # from server/; --no-package to skip the zip build
```

Run it in your own terminal (Claude's sandboxed shell can't read `~/.config/scw`). It finds everything by name, creates what's missing and updates the rest, so a rerun is safe. A full run takes a few minutes (mostly the function builds). At the end it prints the push-relay URL and calls `/health`.

Per environment (`runsteady-<env>`):

| Resource | Settings |
|---|---|
| Serverless SQL Database `runsteady-<env>` | CPU 0–1 (idle costs storage only) |
| Namespace `runsteady-<env>` | env: `RUNSTEADY_ENV`, `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_TOPIC`; secret env: `APNS_KEY_P8` (base64 of the .p8), `RUNSTEADY_SPIKE_TOKEN`, `DATABASE_URL` (once `DB_APP_*` is set) |
| Function `push-relay` | `push_relay.handle`, public, scale 0–1, 256 MB, 30 s |
| Function `push-cron` | `push_relay.handle_cron`, private, same limits; cron `reminders` every 5 min |

All functions come from one `dist/functions.zip` (`scripts/package`), runtime `python312`. `coach-proxy` (`coach_proxy.handle`) joins with C1.

Secrets: Scaleway's secret environment variables on the namespace (encrypted, set by the script), not Secret Manager. Locally they come from `server/.env` (APNs) and `deploy/<env>.env` (spike token, DB key), both gitignored.

**DB access**: the functions log in with their own IAM application `runsteady-db` (create by hand, the deploy key can't manage IAM): policy on project `runsteady` with `ServerlessSQLDatabaseDataReadWrite` (Postgres role `role_readwrite`), an API key, its application id and secret into `deploy/<env>.env`. Schema changes run with the deploy key (admin), not from the functions (K3a).

Dev push-relay URL: `https://runsteadydevgqz4idsc-push-relay.functions.fnc.fr-par.scw.cloud`

## One-time account setup (K0a)

Done by hand in the [console](https://console.scaleway.com). Menu names may have moved.

1. **Account**: register as a business account for I R Labs (KvK, VAT). Add a payment method. Turn on MFA.
2. **Project** `runsteady` (Organization → Projects → Create Project). Everything below lives in it.
3. **Billing alert** (Billing → Consumption → Billing alerts): monthly budget €10, alerts at 50% and 100%, by email. Alerts only warn; Scaleway has no hard spending cap.
4. **Region**: Serverless SQL Database is only offered in Paris (checked 2026-12-13), so the whole backend lives in `fr-par`.
5. **IAM application** `runsteady-deploy` (IAM → Applications) with a policy scoped to project `runsteady`:
   Functions full access, Serverless SQL Database full access, Secret Manager full access, Cockpit/Observability read-only (logs).
   Plus a second rule scoped to the **Organization**: `ProjectReadOnly`. Without it `scw init` can't list projects and quits without saving the config.
   Generate an API key for it, preferred project `runsteady`. The secret key is shown once: keep it in your password manager, never in this repo.
6. **CLI**: `brew install scw`, then in your own terminal `scw -p runsteady init`: paste the access and secret key, region `fr-par`, zone `fr-par-1`, project `runsteady`. Config goes to `~/.config/scw/config.yaml` (Claude's sandboxed shell can't read it; run `scw` commands outside the sandbox).
7. **Check**: each of these lists (empty is fine) without "insufficient permissions":
   `scw -p runsteady function namespace list`, `sdb-sql database list`, `secret secret list`, `cockpit data-source list`, all with `region=fr-par`. `secret secret list` also needs `project-id=…`: without it, it lists organization-wide and is refused (the policy is project-scoped).

## APNs key (K0b)

1. Developer portal → Identifiers → `nl.irlabs.runsteady`: Push Notifications on (no certificates: token auth). The watch App ID needs no push.
2. Keys → + → "Apple Push Notifications service (APNs)", Sandbox & Production. Download the .p8 (once only).
3. Keep it at `~/.config/runsteady/AuthKey_<key id>.p8` (folder 700, file 600) plus a copy in the password manager. Never in the repo (`*.p8` is gitignored).
4. `server/.env`: `APNS_KEY_ID`, `APNS_TEAM_ID=C9RNNUMNBG`, `APNS_KEY_PATH`, `APNS_TOPIC=nl.irlabs.runsteady`. Deployed: `deploy/deploy` puts it into the namespace as secret `APNS_KEY_P8` (base64).
5. Check: an alert push to the sandbox with a made-up device token answers `400 BadDeviceToken` (key, team and topic accepted); `403 InvalidProviderToken` means a wrong key id or team.

Key in use: `J26MFNYKB5` (created 2026-12-13).

