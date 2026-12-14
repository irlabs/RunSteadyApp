"""The store rules, run against MemoryStore and (if TEST_DATABASE_URL is set) PostgresStore, so both
behave the same. Postgres, e.g. Postgres.app:
TEST_DATABASE_URL='postgres://dirk@localhost:5432/runsteady_test?sslmode=disable'
The migrations run there first (role_readwrite must exist: CREATE ROLE role_readwrite)."""

import os
import runpy
import uuid
from datetime import UTC, datetime, timedelta
from pathlib import Path

import pytest

from runsteady_server.store import DueReminder, MemoryStore, PostgresStore, connect

URL = os.environ.get("TEST_DATABASE_URL", "")
SERVER = Path(__file__).parent.parent
NOW = datetime(2026, 12, 13, 12, 0, tzinfo=UTC)
A, B = str(uuid.uuid4()), str(uuid.uuid4())
RUN = str(uuid.uuid4())
TOKEN = "ab" * 32


def fresh_postgres():
    conn = connect(URL)
    try:
        conn.run("DROP TABLE IF EXISTS runs, installs, rate_limits, spike_devices, schema_migrations")
        migrate = runpy.run_path(str(SERVER / "scripts" / "migrate.py"))["migrate"]
        assert migrate(conn) == ["001_installs_runs.sql"]
        assert migrate(conn) == []  # each file once
    finally:
        conn.close()
    return PostgresStore(URL)


@pytest.fixture(params=["memory", pytest.param("postgres", marks=pytest.mark.skipif(
    not URL, reason="TEST_DATABASE_URL not set"))])
def db(request):
    store = MemoryStore() if request.param == "memory" else fresh_postgres()
    yield store
    store.close()


def with_installs(db):
    assert db.create_install(A, "hash-a", NOW)
    assert not db.create_install(A, "other", NOW)
    db.create_install(B, "hash-b", NOW)
    db.set_device(A, TOKEN, "sandbox")
    return db


def test_installs(db):
    with_installs(db)
    a = db.install(A)
    assert (a.secret_hash, a.device_token, a.environment) == ("hash-a", TOKEN, "sandbox")
    assert db.install(str(uuid.uuid4())) is None
    db.set_device(B, TOKEN, "production")  # same phone, new install
    assert db.install(A).device_token is None
    assert db.install(B).environment == "production"
    db.forget_device(B)
    assert db.install(B).device_token is None


def test_run_ended_then_received(db):
    with_installs(db)
    assert db.run_ended(RUN, A, NOW, NOW + timedelta(hours=2), NOW)
    assert not db.run_ended(RUN, A, NOW, NOW + timedelta(hours=2), NOW)  # repeated
    assert db.due_reminders(NOW + timedelta(hours=2)) == [DueReminder(RUN, A, TOKEN, "sandbox")]
    assert db.run_received(RUN, A, NOW) == NOW + timedelta(hours=2)  # its due marker can go
    assert db.run_received(RUN, A, NOW) is None  # already received
    assert db.due_reminders(NOW + timedelta(hours=3)) == []


def test_received_first_means_no_push(db):
    with_installs(db)
    assert db.run_received(RUN, A, NOW) is None  # no reminder known yet
    assert not db.run_ended(RUN, A, NOW, NOW + timedelta(hours=2), NOW)
    assert db.due_reminders(NOW + timedelta(hours=3)) == []


def test_another_install_cant_touch_a_run(db):
    with_installs(db)
    db.run_ended(RUN, A, NOW, NOW + timedelta(hours=2), NOW)
    assert not db.run_ended(RUN, B, NOW, NOW, NOW)
    assert db.run_received(RUN, B, NOW) is None
    assert len(db.due_reminders(NOW + timedelta(hours=2))) == 1


def test_reminders_due_once_and_only_with_a_token(db):
    with_installs(db)
    db.run_ended(RUN, A, NOW, NOW + timedelta(hours=2), NOW)
    db.run_ended(str(uuid.uuid4()), B, NOW, NOW + timedelta(hours=2), NOW)  # B has no token
    db.run_ended(str(uuid.uuid4()), A, NOW, None, NOW)  # no reminder asked
    assert db.due_reminders(NOW + timedelta(hours=1)) == []
    assert [d.run_id for d in db.due_reminders(NOW + timedelta(hours=2))] == [RUN]
    db.mark_reminded(RUN, NOW + timedelta(hours=2))
    assert db.due_reminders(NOW + timedelta(hours=4)) == []


def test_purge(db):
    with_installs(db)
    db.run_ended(RUN, A, NOW, None, NOW)
    db.run_received(str(uuid.uuid4()), A, NOW + timedelta(hours=12))
    db.hit("x", NOW)
    assert db.purge(NOW + timedelta(hours=23)) == {"runs": 0, "installs": 0, "rate_limits": 0}
    assert db.purge(NOW + timedelta(hours=25)) == {"runs": 1, "installs": 0, "rate_limits": 1}
    db.touch(A, NOW + timedelta(days=10))
    assert db.purge(NOW + timedelta(days=91)) == {"runs": 1, "installs": 1, "rate_limits": 0}
    assert db.install(B) is None and db.install(A) is not None


def test_hits_count_per_bucket_and_window(db):
    assert [db.hit("a", NOW), db.hit("a", NOW), db.hit("b", NOW)] == [1, 2, 1]
    assert db.hit("a", NOW + timedelta(hours=1)) == 1
