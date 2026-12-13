-- K3a: app installs (phone credentials + APNs token), runs waiting for their check-in, rate limit
-- counters. Replaces the K2 spike table. Only ids and times: no health data (K5).

CREATE TABLE IF NOT EXISTS installs (
    install_id   uuid PRIMARY KEY,
    -- sha256 (hex) of the install secret; the secret itself never reaches the database
    secret_hash  text NOT NULL,
    device_token text,
    environment  text CHECK (environment IN ('sandbox', 'production')),
    created_at   timestamptz NOT NULL DEFAULT now(),
    -- every authenticated request; installs idle for 90 days are deleted (CRON)
    last_seen_at timestamptz NOT NULL DEFAULT now()
);

-- One row per run, from the watch's /run-ended or the phone's /run-received, whichever comes first.
CREATE TABLE IF NOT EXISTS runs (
    run_id      uuid PRIMARY KEY,
    install_id  uuid NOT NULL REFERENCES installs ON DELETE CASCADE,
    ended_at    timestamptz,           -- from the watch; NULL while only the phone reported
    remind_at   timestamptz,           -- from the watch (ReminderRule); NULL: no reminder
    received_at timestamptz,           -- the phone has the run: no push, no reminder
    reminded_at timestamptz,           -- the CRON sent the reminder
    created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS runs_due ON runs (remind_at)
    WHERE received_at IS NULL AND reminded_at IS NULL;

-- Fixed-window request counters (per install, and global ones).
CREATE TABLE IF NOT EXISTS rate_limits (
    bucket       text NOT NULL,
    window_start timestamptz NOT NULL,
    hits         integer NOT NULL,
    PRIMARY KEY (bucket, window_start)
);

GRANT SELECT, INSERT, UPDATE, DELETE ON installs, runs, rate_limits TO role_readwrite;

DROP TABLE IF EXISTS spike_devices;
