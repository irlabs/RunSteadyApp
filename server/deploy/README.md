# Deploy (not set up yet)

Planned: Scaleway, region `nl-ams` (Amsterdam), two namespaces `runsteady-dev` and `runsteady-prod`.

Functions, all from `dist/functions.zip` (`scripts/package`), runtime `python312`:

| Function     | Handler                   | Trigger         |
|--------------|---------------------------|-----------------|
| coach-proxy  | `coach_proxy.handle`      | HTTP            |
| push-relay   | `push_relay.handle`       | HTTP            |
| push-cron    | `push_relay.handle_cron`  | CRON, every ~5 min |

Each with a low `max-scale`. Secrets via Secret Manager, never in this repo.
Tooling (Terraform vs `scw` CLI script) still to choose.
