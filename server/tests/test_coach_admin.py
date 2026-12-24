import uuid

import pytest

from runsteady_server.coach_proxy import admin

ID = str(uuid.uuid4())


@pytest.fixture
def run(store, monkeypatch, capsys):
    monkeypatch.setattr(admin, "database_url", lambda env: env)
    monkeypatch.setattr(admin, "PostgresStore", lambda url: store)

    def run(*argv):
        code = admin.main(list(argv))
        out = capsys.readouterr()
        return code, out.out + out.err
    return run


def test_allow(run, store):
    assert run("coach-allow", "add", ID.upper(), "Anna")[0] == 0
    assert store.is_coach_allowed(ID)
    assert "Anna  (never seen" in run("coach-allow", "list")[1]
    assert run("coach-allow", "remove", ID)[0] == 0
    assert run("coach-allow", "remove", ID)[0] == 1
    assert not store.is_coach_allowed(ID)


def test_allow_needs_an_id_and_a_note(run, store):
    assert run("coach-allow", "add", "nope", "Anna")[0] == 1
    assert run("coach-allow", "add", ID)[0] == 1
    assert store.allowlist == {}


def test_settings(run, store):
    assert "daily_usd              1.00  (default)" in run("coach-settings")[1]
    assert run("coach-settings", "daily_usd", "2.5")[0] == 0
    code, out = run("coach-settings", "enabled", "off")
    assert code == 0 and "enabled                off\n" in out and "2.5\n" in out
    run("coach-settings", "daily_usd", "default")
    assert store.settings == {"enabled": "off"}


@pytest.mark.parametrize("change", [
    ("daily_usd", "lots"), ("daily_usd", "-1"), ("daily_usd", "nan"), ("enabled", "yes"),
    ("calls_per_day", "1.5"), ("nope", "1"), ("nope", "default"), ("daily_usd",)])
def test_a_wrong_setting_is_not_saved(run, store, change):
    assert run("coach-settings", *change)[0] == 1
    assert store.settings == {}
