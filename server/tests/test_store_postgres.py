"""PostgresStore against a real database; skipped unless TEST_DATABASE_URL is set, e.g.
TEST_DATABASE_URL='postgres://dirk@localhost:5432/runsteady_test?sslmode=disable' (Postgres.app).
Creates the schema there (role_readwrite must exist: CREATE ROLE role_readwrite)."""

import os
import runpy
from pathlib import Path

import pytest

from runsteady_server.push_relay.store import Device, PostgresStore, connect

URL = os.environ.get("TEST_DATABASE_URL", "")
pytestmark = pytest.mark.skipif(not URL, reason="TEST_DATABASE_URL not set")


@pytest.fixture
def store(monkeypatch):
    monkeypatch.setenv("DATABASE_URL", URL)
    migrate = runpy.run_path(str(Path(__file__).parent.parent / "scripts" / "migrate.py"))
    migrate["main"]()
    migrate["main"]()  # idempotent
    conn = connect(URL)
    conn.run("DELETE FROM spike_devices")
    conn.close()
    return PostgresStore(URL)


def test_save_update_forget(store):
    store.save(Device("ab" * 32, "sandbox"))
    store.save(Device("ab" * 32, "production"))
    store.save(Device("cd" * 32, "sandbox"))
    assert sorted(store.all(), key=lambda d: d.token) == [
        Device("ab" * 32, "production"), Device("cd" * 32, "sandbox")]
    store.forget("ab" * 32)
    assert store.all() == [Device("cd" * 32, "sandbox")]
