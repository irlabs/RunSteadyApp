# Run Steady dashboard

Costs and usage, collected and shown on the laptop only ([TASKS.md](../TASKS.md) Phase DA). `prototype.html` is the approved design with mock data.

```bash
cd dashboard
scripts/install-collector      # collect now and every hour (launchd); rerun after moving the repo
scripts/uninstall-collector    # stop; keeps the data
uv run dashboard collect       # once, by hand
uv run dashboard costs         # one line per count by Scaleway: from, to, cost
uv run pytest
uv run ruff check .
```

- The job runs for a few seconds at :05 as `runsteady-usage-collector` (launchd label `nl.irlabs.runsteady.usage-collector`), with `uv`, Python and `scw` under it.
- Data: `data/dashboard.db` (SQLite) and `data/collect.log`, gitignored, kept for good. There's no other copy.
- Scaleway: the `scw` CLI with the read-only profile `runsteady-dashboard`. Each collect saves the month's total per resource; costs are the differences ([scaleway.py](src/runsteady_dashboard/scaleway.py)).
- A failed collect ends up in the log, and the next one makes up for it: the cost then belongs to the longer interval.
