-- DA3: how often what happened, per hour and app version, for the costs and usage dashboard.
-- Counts only, no ids. Kept 400 days (store.py USAGE_RETENTION).

CREATE TABLE IF NOT EXISTS usage_counts (
    hour        timestamptz NOT NULL,  -- its start
    -- version+build from X-App-Version, or 'unknown' (usage.py)
    app_version text NOT NULL,
    event       text NOT NULL,
    count       integer NOT NULL,
    PRIMARY KEY (hour, app_version, event)
);

GRANT SELECT, INSERT, UPDATE, DELETE ON usage_counts TO role_readwrite;

-- The app version that asked for the reminder: the CRON sends it, without a request.
ALTER TABLE runs ADD COLUMN IF NOT EXISTS app_version text;
