# Deploy

Scaleway, region `fr-par` (Paris; Serverless SQL Database is only offered there), two namespaces `runsteady-dev` and `runsteady-prod`.
Tooling: `scw` CLI scripts in this folder (to do, K0c), run with the CLI profile `runsteady`.

Functions, all from `dist/functions.zip` (`scripts/package`), runtime `python312`:

| Function     | Handler                   | Trigger         |
|--------------|---------------------------|-----------------|
| coach-proxy  | `coach_proxy.handle`      | HTTP            |
| push-relay   | `push_relay.handle`       | HTTP            |
| push-cron    | `push_relay.handle_cron`  | CRON, every ~5 min |

Each with a low `max-scale`. Secrets via Secret Manager, never in this repo.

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

Later (K0c): a second IAM application `runsteady-db` for the functions at runtime. Serverless SQL Database uses an IAM key as its login, so the functions get their own, narrow one.
