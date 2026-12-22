import json
import subprocess
from datetime import UTC, datetime, timedelta
from pathlib import Path

import pytest

from runsteady_dashboard import cli, db, scaleway
from runsteady_dashboard.scaleway import Charge, Month

FIXTURES = Path(__file__).parent / "fixtures"
DEC, JAN = Month(2026, 12), Month(2027, 1)
DB_CPU = "/paas/serverless_sqldb/cpu_consumption/fr-par"
DB_STORAGE = "/paas/serverless_sqldb/data_storage/fr-par"


def recorded(month: Month) -> str:
    return (FIXTURES / f"charges-{month}.json").read_text()


def at(day: int, hour: int = 0, month: int = 12, year: int = 2026) -> datetime:
    return datetime(year, month, day, hour, tzinfo=UTC)


@pytest.fixture
def conn(tmp_path):
    connection = db.connect(tmp_path / "data" / "test.db")
    yield connection
    connection.close()


def charge(nanos: int, updated_at: datetime, sku: str = "cpu") -> Charge:
    return Charge("res-1", "runsteady-dev", "runsteady", sku, "EUR", nanos, updated_at)


def snapshot(conn, month, fetched_at, *charges):
    scaleway.save(conn, month, fetched_at, list(charges))


def intervals(conn):
    return [(c.start, c.end, c.sku, c.nanos) for c in scaleway.costs(conn)]


# --- Months ------------------------------------------------------------------------


def test_month_bounds():
    assert (DEC.start, DEC.end) == (at(1), at(1, month=1, year=2027))
    assert DEC.next() == JAN
    assert str(JAN) == "2027-01"
    assert Month.of(at(31, 23)) == DEC


def test_the_first_time_only_this_month():
    assert scaleway.months_to_collect(None, at(22)) == [DEC]


def test_last_month_is_collected_until_its_total_settles():
    first = at(1, 1, month=1, year=2027)
    assert scaleway.months_to_collect(JAN, first) == [DEC, JAN]
    assert scaleway.months_to_collect(JAN, first + scaleway.SETTLE) == [JAN]


def test_after_a_long_gap_every_month_since():
    assert scaleway.months_to_collect(DEC, at(20, month=2, year=2027)) == [
        DEC, JAN, Month(2027, 2)]


# --- Recorded answers -----------------------------------------------------------------


def test_one_total_per_resource_and_sku():
    charges = scaleway.parse(recorded(DEC), DEC)
    raw = json.loads(recorded(DEC))
    totals = {(c.resource_name, c.sku): c.nanos for c in charges}
    assert len(raw) == 17 and len(charges) == 7  # storage comes in 11 pieces
    assert totals["runsteady-dev", DB_CPU] == 3_479_676_200
    assert totals["runsteady-dev", DB_STORAGE] == 63_104_001
    assert {c.updated_at for c in charges} == {
        datetime(2026, 12, 22, 18, 14, 7, 200798, tzinfo=UTC)}


def test_another_months_charges_are_not_this_months():
    """Asking for November answers with December's charges, clamped to €0."""
    november = Month(2026, 11)
    assert json.loads(recorded(november))
    assert scaleway.parse(recorded(november), november) == []


def test_fetch_asks_for_the_whole_month():
    calls = []

    def run(command, **_):
        calls.append(command)
        return subprocess.CompletedProcess(command, 0, recorded(DEC), "")

    assert len(scaleway.fetch(DEC, run=run)) == 7
    (command,) = calls
    assert "start-date-after=2026-12-01T00:00:00Z" in command
    assert "end-date-before=2027-01-01T00:00:00Z" in command
    assert command[1:3] == ["-p", "runsteady-dashboard"]


def test_a_failed_fetch_says_why():
    def run(command, **_):
        return subprocess.CompletedProcess(command, 1, '{"error": "no such profile"}', "")

    with pytest.raises(scaleway.FetchError, match="no such profile"):
        scaleway.fetch(DEC, run=run)


def test_an_unreadable_answer_is_a_fetch_error():
    def run(command, **_):
        return subprocess.CompletedProcess(command, 0, '[{"sku": "x"}]', "")

    with pytest.raises(scaleway.FetchError):
        scaleway.fetch(DEC, run=run)


# --- Costs: differences between snapshots -------------------------------------------


def test_cost_is_the_difference_between_refreshes(conn):
    snapshot(conn, DEC, at(22, 10), charge(1000, at(22, 9)))
    snapshot(conn, DEC, at(22, 11), charge(1300, at(22, 10)))
    assert intervals(conn) == [
        (at(1), at(22, 9), "cpu", 1000),  # everything before the first snapshot
        (at(22, 9), at(22, 10), "cpu", 300),
    ]


def test_no_refresh_no_interval(conn):
    """The same `updated_at` again: Scaleway hasn't counted yet, which isn't an hour of €0."""
    snapshot(conn, DEC, at(22, 10), charge(1000, at(22, 9)))
    snapshot(conn, DEC, at(22, 11), charge(1000, at(22, 9)))
    snapshot(conn, DEC, at(22, 12), charge(1600, at(22, 12)))
    assert intervals(conn)[1:] == [(at(22, 9), at(22, 12), "cpu", 600)]


def test_a_gap_is_one_interval(conn):
    snapshot(conn, DEC, at(20, 22), charge(1000, at(20, 22)))
    snapshot(conn, DEC, at(22, 9), charge(5000, at(22, 9)))
    assert intervals(conn)[1:] == [(at(20, 22), at(22, 9), "cpu", 4000)]


def test_a_resource_that_appears_later_starts_at_the_refresh_before(conn):
    snapshot(conn, DEC, at(22, 9), charge(1000, at(22, 9)))
    snapshot(conn, DEC, at(22, 10), charge(1000, at(22, 10)), charge(50, at(22, 10), "storage"))
    assert intervals(conn)[1:] == [(at(22, 9), at(22, 10), "cpu", 0),
                                   (at(22, 9), at(22, 10), "storage", 50)]


def test_a_resource_missing_from_one_answer_costs_nothing_extra(conn):
    storage = charge(50, at(22, 9), "storage")
    snapshot(conn, DEC, at(22, 9), charge(1000, at(22, 9)), storage)
    snapshot(conn, DEC, at(22, 10), charge(1100, at(22, 10)))
    snapshot(conn, DEC, at(22, 11), charge(1200, at(22, 11)), charge(70, at(22, 11), "storage"))
    assert sum(n for *_, sku, n in intervals(conn) if sku == "storage") == 70


def test_a_new_month_starts_at_zero(conn):
    snapshot(conn, DEC, at(31, 23), charge(9000, at(31, 23)))
    snapshot(conn, JAN, at(1, 2, 1, 2027), charge(40, at(1, 2, 1, 2027)))
    assert intervals(conn)[-1] == (JAN.start, at(1, 2, 1, 2027), "cpu", 40)


def test_after_the_months_end_the_rest_belongs_to_its_last_hours(conn):
    snapshot(conn, DEC, at(31, 22), charge(9000, at(31, 22)))
    snapshot(conn, DEC, at(1, 2, 1, 2027), charge(9200, at(1, 2, 1, 2027)))
    snapshot(conn, DEC, at(2, 2, 1, 2027), charge(9250, at(2, 2, 1, 2027)))  # still settling
    assert intervals(conn)[1:] == [(at(31, 22), DEC.end, "cpu", 250)]


def test_costs_add_up_to_the_last_total(conn):
    for hour, nanos in enumerate([100, 90, 400, 400, 950]):  # 90: Scaleway corrected itself
        snapshot(conn, DEC, at(22, hour), charge(nanos, at(22, hour)))
    assert sum(n for *_, n in intervals(conn)) == 950


# --- collect -----------------------------------------------------------------------------


def test_collect_saves_each_month_and_remembers_the_last(conn):
    asked = []

    def fetch(month):
        asked.append(month)
        return scaleway.parse(recorded(month), month) if month == DEC else []

    scaleway.collect(conn, at(22, 19), fetch=fetch)
    # January: nothing charged yet, but it was fetched
    scaleway.collect(conn, at(1, 1, 1, 2027), fetch=fetch)
    assert asked == [DEC, DEC, JAN]
    assert scaleway.last_month(conn) == JAN
    assert sum(c.nanos for c in scaleway.costs(conn)) == 3_550_475_201


def test_collect_tries_again_right_after_waking(conn):
    """launchd starts the missed job on wake, often before the Wi-Fi is back."""
    waits, answers = [], [scaleway.FetchError("no network"), []]

    def fetch(_month):
        answer = answers.pop(0)
        if isinstance(answer, Exception):
            raise answer
        return answer

    scaleway.collect(conn, at(22), fetch=fetch, sleep=waits.append)
    assert len(waits) == 1 and scaleway.last_month(conn) == DEC


def test_collect_gives_up_and_saves_nothing(conn):
    def fetch(_month):
        raise scaleway.FetchError("no network")

    with pytest.raises(scaleway.FetchError):
        scaleway.collect(conn, at(22), fetch=fetch, sleep=lambda _s: None)
    assert scaleway.last_month(conn) is None


def test_cli_reports_a_failure_with_exit_code_1(tmp_path, monkeypatch, capsys):
    def broken(*_a, **_k):
        raise scaleway.FetchError("no network")

    monkeypatch.setattr(scaleway, "collect", broken)
    assert cli.main(["--db", str(tmp_path / "x.db"), "collect"]) == 1
    assert "no network" in capsys.readouterr().err


def test_cli_prints_costs_per_refresh(tmp_path, capsys):
    path = tmp_path / "x.db"
    connection = db.connect(path)
    snapshot(connection, DEC, at(22, 9), charge(3_000_000_000, at(22, 9)))
    snapshot(connection, DEC, at(22, 10), charge(3_250_000_000, at(22, 10)))
    connection.close()
    assert cli.main(["--db", str(path), "costs"]) == 0
    assert "0.250000 EUR" in capsys.readouterr().out.splitlines()[-1]


def test_reopening_keeps_the_data(tmp_path):
    path = tmp_path / "x.db"
    for hour in (9, 10):
        connection = db.connect(path)
        snapshot(connection, DEC, at(22, hour), charge(hour, at(22, hour)))
        connection.close()
    connection = db.connect(path)
    assert len(scaleway.costs(connection)) == 2
    assert timedelta(hours=1) == scaleway.costs(connection)[1].end - at(22, 9)
    connection.close()
