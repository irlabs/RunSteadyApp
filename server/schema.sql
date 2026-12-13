-- Run Steady server schema. Applied by deploy/deploy (scripts/migrate.py) with the deploy key
-- (role_admin); the functions log in as role_readwrite and can't create tables.
-- Idempotent: every statement can run again. K3a replaces the spike table with installs + runs.

-- K2 spike: APNs device tokens the phones registered (no install id yet).
CREATE TABLE IF NOT EXISTS spike_devices (
    device_token text PRIMARY KEY,
    environment  text NOT NULL CHECK (environment IN ('sandbox', 'production')),
    updated_at   timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT, INSERT, UPDATE, DELETE ON spike_devices TO role_readwrite;
