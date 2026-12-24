-- PX2–PX4: the coach proxy. Its own ids, never next to an install id in one row. No chat or prompt text.

-- One row per coach id the phones made (trust on first use). Idle for 90 days: deleted (CRON). The same
-- phone then simply registers again, with the same secret.
CREATE TABLE IF NOT EXISTS coach_installs (
    coach_id     uuid PRIMARY KEY,
    -- sha256 (hex) of the coach secret
    secret_hash  text NOT NULL,
    created_at   timestamptz NOT NULL,
    last_seen_at timestamptz NOT NULL
);

-- Who gets the coach. Apart from coach_installs, whose purge must not lock a tester out
-- (scripts/coach-allow). The note says who it is: only here, never in a log line.
CREATE TABLE IF NOT EXISTS coach_allowlist (
    coach_id uuid PRIMARY KEY,
    note     text NOT NULL,
    added_at timestamptz NOT NULL
);

-- One row per call to the model, made before it starts. Kept 90 days.
CREATE TABLE IF NOT EXISTS coach_calls (
    call_id            uuid PRIMARY KEY,
    at                 timestamptz NOT NULL,
    coach_id           uuid NOT NULL,
    -- random, made by the app per check-in. Not the session id: the reports use that
    check_in_id        uuid NOT NULL,
    purpose            text NOT NULL,
    -- of the instructions, model and effort together (coach_proxy/prompts.py)
    version            integer NOT NULL,
    model              text NOT NULL,
    effort             text NOT NULL,
    app_version        text NOT NULL,
    input_tokens       integer NOT NULL DEFAULT 0,
    cache_write_tokens integer NOT NULL DEFAULT 0,
    cache_read_tokens  integer NOT NULL DEFAULT 0,
    output_tokens      integer NOT NULL DEFAULT 0,
    cost_usd           numeric(14, 8) NOT NULL DEFAULT 0,
    duration_ms        integer,
    -- 'started' until the model answers, and for good when the function was stopped halfway
    outcome            text NOT NULL DEFAULT 'started'
);
CREATE INDEX IF NOT EXISTS coach_calls_at ON coach_calls (at);
CREATE INDEX IF NOT EXISTS coach_calls_check_in ON coach_calls (check_in_id);

-- Off switch and limits that differ from the code's defaults (coach_proxy/limits.py, scripts/coach-settings).
CREATE TABLE IF NOT EXISTS coach_settings (
    key        text PRIMARY KEY,
    value      text NOT NULL,
    updated_at timestamptz NOT NULL
);

GRANT SELECT, INSERT, UPDATE, DELETE ON coach_installs, coach_allowlist, coach_calls, coach_settings
    TO role_readwrite;
