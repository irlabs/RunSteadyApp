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

from runsteady_server.store import DueReminder, MemoryStore, PostgresStore, Received, connect

URL = os.environ.get("TEST_DATABASE_URL", "")
SERVER = Path(__file__).parent.parent
NOW = datetime(2026, 12, 13, 12, 0, tzinfo=UTC)
A, B = str(uuid.uuid4()), str(uuid.uuid4())
RUN = str(uuid.uuid4())
TOKEN = "ab" * 32
V = "0.9+261222.181500"


def fresh_postgres():
    conn = connect(URL)
    try:
        conn.run("DROP TABLE IF EXISTS runs, installs, rate_limits, usage_counts, "
                 "spike_devices, schema_migrations")
        migrate = runpy.run_path(str(SERVER / "scripts" / "migrate.py"))["migrate"]
        assert migrate(conn) == ["001_installs_runs.sql", "002_usage_counts.sql"]
        assert migrate(conn) == []  # each file once
    finally:
        conn.close()
    return PostgresStore(URL)


def test_connecting_waits_for_a_slow_wake_within_the_function_timeout(monkeypatch):
    """A wake took ~31 s on 2026-12-23. deploy/deploy lets a function run 90 s."""
    import pg8000.native

    seen = {}
    monkeypatch.setattr(pg8000.native, "Connection", lambda **kwargs: seen.update(kwargs))
    connect("postgres://u:p@db.test:5432/x?sslmode=require")
    assert 45 <= seen["timeout"] <= 90 - 20


@pytest.fixture(params=["memory", pytest.param("postgres", marks=pytest.mark.skipif(
    not URL, reason="TEST_DATABASE_URL not set"))])
def db(request):
    store = MemoryStore() if request.param == "memory" else fresh_postgres()
    yield store
    store.close()


def usage_counts(db):
    if isinstance(db, MemoryStore):
        return db.usage
    return {tuple(key): n for *key, n in
            db._run("SELECT hour, app_version, event, count FROM usage_counts")}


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
    assert db.run_ended(RUN, A, NOW, NOW + timedelta(hours=2), NOW, V)
    assert not db.run_ended(RUN, A, NOW, NOW + timedelta(hours=2), NOW, V)  # repeated
    assert db.due_reminders(NOW + timedelta(hours=2)) == [
        DueReminder(RUN, A, TOKEN, "sandbox", V)]
    # its due marker can go
    assert db.run_received(RUN, A, NOW) == Received(False, NOW + timedelta(hours=2))
    assert db.run_received(RUN, A, NOW) == Received(False, None)  # already received
    assert db.due_reminders(NOW + timedelta(hours=3)) == []


def test_received_first_means_no_push(db):
    with_installs(db)
    assert db.run_received(RUN, A, NOW) == Received(True, None)  # no reminder known yet
    assert not db.run_ended(RUN, A, NOW, NOW + timedelta(hours=2), NOW, V)
    assert db.due_reminders(NOW + timedelta(hours=3)) == []


def test_another_install_cant_touch_a_run(db):
    with_installs(db)
    db.run_ended(RUN, A, NOW, NOW + timedelta(hours=2), NOW, V)
    assert not db.run_ended(RUN, B, NOW, NOW, NOW, V)
    assert db.run_received(RUN, B, NOW) == Received(False, None)
    assert len(db.due_reminders(NOW + timedelta(hours=2))) == 1


def test_reminders_due_once_and_only_with_a_token(db):
    with_installs(db)
    db.run_ended(RUN, A, NOW, NOW + timedelta(hours=2), NOW, V)
    db.run_ended(str(uuid.uuid4()), B, NOW, NOW + timedelta(hours=2), NOW, V)  # B has no token
    db.run_ended(str(uuid.uuid4()), A, NOW, None, NOW, V)  # no reminder asked
    assert db.due_reminders(NOW + timedelta(hours=1)) == []
    assert [d.run_id for d in db.due_reminders(NOW + timedelta(hours=2))] == [RUN]
    db.mark_reminded(RUN, NOW + timedelta(hours=2))
    assert db.due_reminders(NOW + timedelta(hours=4)) == []


def test_purge(db):
    with_installs(db)
    db.run_ended(RUN, A, NOW, None, NOW, V)
    db.run_received(str(uuid.uuid4()), A, NOW + timedelta(hours=12))
    db.hit("x", NOW)
    assert db.purge(NOW + timedelta(hours=23)) == {"runs": 0, "installs": 0, "rate_limits": 0,
                                                      "usage_counts": 0}
    assert db.purge(NOW + timedelta(hours=25)) == {"runs": 1, "installs": 0, "rate_limits": 1,
                                                      "usage_counts": 0}
    db.touch(A, NOW + timedelta(days=10))
    assert db.purge(NOW + timedelta(days=91)) == {"runs": 1, "installs": 1, "rate_limits": 0,
                                                      "usage_counts": 0}
    assert db.install(B) is None and db.install(A) is not None


def test_hits_count_per_bucket_and_window(db):
    assert [db.hit("a", NOW), db.hit("a", NOW), db.hit("b", NOW)] == [1, 2, 1]
    assert db.hit("a", NOW + timedelta(hours=1)) == 1


def test_a_reminder_knows_the_app_version_that_asked_for_it(db):
    with_installs(db)
    db.run_ended(RUN, A, NOW, NOW, NOW, "1.0+1")
    assert [d.app_version for d in db.due_reminders(NOW)] == ["1.0+1"]


def test_usage_counts(db):
    for event in ("run-ended", "run-ended", "push-sent"):
        db.count(NOW, V, event)
    db.count(NOW, "unknown", "run-ended")
    db.count(NOW + timedelta(hours=1), V, "run-ended")
    assert usage_counts(db) == {
        (NOW, V, "run-ended"): 2, (NOW, V, "push-sent"): 1, (NOW, "unknown", "run-ended"): 1,
        (NOW + timedelta(hours=1), V, "run-ended"): 1}
    assert db.purge(NOW + timedelta(days=400))["usage_counts"] == 0
    assert db.purge(NOW + timedelta(days=400, minutes=1))["usage_counts"] == 3
