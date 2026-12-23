import base64
import gzip
import json
import subprocess
import sys
import uuid

import pytest
from conftest import App, call, make_event

from runsteady_server.api import handle
from runsteady_server.reports import crypto
from runsteady_server.reports.bucket import FolderBucket
from runsteady_server.reports.pull import pull

KEY = bytes(range(32))
REPORT = {"schemaVersion": 1, "chat": [{"role": "runner", "text": "Knie doet pijn ☹"}]}


@pytest.fixture
def bucket(tmp_path, monkeypatch) -> FolderBucket:
    monkeypatch.delenv("REPORTS_BUCKET", raising=False)
    monkeypatch.setenv("REPORTS_DIR", str(tmp_path / "bucket"))
    monkeypatch.setenv("REPORTS_KEY", base64.b64encode(KEY).decode())
    return FolderBucket(tmp_path / "bucket")


@pytest.fixture
def phone(app: App) -> App:
    assert call("/register", {"device_token": "ab" * 32, "environment": "sandbox"},
                app.headers)[0] == 200
    return app


def send(method: str, path: str, body=None, headers=None) -> tuple[int, dict]:
    response = handle(make_event(method, path, body, headers), {})
    return response["statusCode"], json.loads(response["body"])


def envelope(reporter: str, session: str, content=REPORT, **changes) -> dict:
    zipped = base64.b64encode(gzip.compress(json.dumps(content).encode())).decode()
    return {"schema_version": 1, "reporter_id": reporter, "session_id": session,
            "day": "2026-12-16", "gzip": zipped, **changes}


def ids() -> tuple[str, str]:
    return str(uuid.uuid4()), str(uuid.uuid4())


def names(bucket) -> list[str]:
    return [name for name, _ in bucket.objects("reports/")]


def test_a_report_is_stored_encrypted_under_the_reporter_id(bucket, phone):
    reporter, session = ids()
    status, _ = send("PUT", f"/reports/{session}", envelope(reporter, session), phone.headers)
    assert status == 200
    name = f"reports/{reporter}/2026-12-16-{session}.json"
    assert names(bucket) == [name]
    blob = bucket.get(name)
    assert b"\x1f\x8b" not in blob[:16] and b"Knie" not in blob
    assert json.loads(gzip.decompress(crypto.decrypt(KEY, name, blob))) == REPORT
    # The push install's id is nowhere near it.
    assert phone.id not in name


def test_sending_again_overwrites(bucket, phone):
    reporter, session = ids()
    for text in ("first", "second"):
        send("PUT", f"/reports/{session}", envelope(reporter, session, {"t": text}), phone.headers)
    [name] = names(bucket)
    assert json.loads(gzip.decompress(crypto.decrypt(KEY, name, bucket.get(name)))) == {"t": "second"}


def test_uppercase_ids_land_in_the_same_place(bucket, phone):
    reporter, session = ids()
    body = envelope(reporter.upper(), session.upper())
    assert send("PUT", f"/reports/{session.upper()}", body, phone.headers)[0] == 200
    assert names(bucket) == [f"reports/{reporter}/2026-12-16-{session}.json"]


def test_feedback_is_its_own_object_and_logs_short_ids(bucket, phone, capsys):
    reporter, session = ids()
    for stamp in ("20261216T180000Z", "20261216T190000Z"):
        body = envelope(reporter, session, {"text": "odd"}, created_at=stamp)
        assert send("PUT", f"/reports/{session}/feedback", body, phone.headers)[0] == 200
    assert names(bucket) == [f"reports/{reporter}/feedback/{session}-20261216T180000Z.json",
                             f"reports/{reporter}/feedback/{session}-20261216T190000Z.json"]
    out = capsys.readouterr().out
    assert f"feedback reporter={reporter[:8]} session={session[:8]}" in out
    assert reporter not in out and session not in out and phone.id[:8] not in out.split("feedback")[1]


@pytest.mark.parametrize(("change", "status"), [
    ({"schema_version": 99}, 422),
    ({"schema_version": True}, 422),
    ({"reporter_id": "../../etc"}, 422),
    ({"session_id": str(uuid.uuid4())}, 422),
    ({"day": "2026-12-16/../x"}, 422),
    ({"day": "2026-12-16\n"}, 422),
    ({"day": None}, 422),
    ({"gzip": "not base64!"}, 422),
    ({"gzip": base64.b64encode(b"plain").decode()}, 422),
    ({"gzip": base64.b64encode(b"\x1f\x8b" + bytes(1_000_001)).decode()}, 413),
])
def test_a_bad_envelope_is_refused(bucket, phone, change, status):
    reporter, session = ids()
    body = {**envelope(reporter, session), **change}
    assert send("PUT", f"/reports/{session}", body, phone.headers)[0] == status
    assert names(bucket) == []


def test_feedback_needs_a_timestamp(bucket, phone):
    reporter, session = ids()
    path = f"/reports/{session}/feedback"
    assert send("PUT", path, envelope(reporter, session), phone.headers)[0] == 422


def test_unknown_installs_are_refused(bucket, app):
    reporter, session = ids()
    assert send("PUT", f"/reports/{session}", envelope(reporter, session))[0] == 401
    assert send("PUT", f"/reports/{session}", envelope(reporter, session), app.headers)[0] == 401
    assert send("DELETE", "/reports", headers={**app.headers, "X-Reporter-Id": reporter})[0] == 401
    assert names(bucket) == []


def test_not_configured_is_a_5xx_so_the_phone_keeps_its_reports(monkeypatch, phone):
    for name in ("REPORTS_BUCKET", "REPORTS_DIR", "REPORTS_KEY"):
        monkeypatch.delenv(name, raising=False)
    reporter, session = ids()
    assert send("PUT", f"/reports/{session}", envelope(reporter, session), phone.headers)[0] == 503


def test_delete_removes_only_this_reporters_objects(bucket, phone):
    (mine, session), (other, other_session) = ids(), ids()
    send("PUT", f"/reports/{session}", envelope(mine, session), phone.headers)
    send("PUT", f"/reports/{session}/feedback",
         envelope(mine, session, created_at="20261216T180000Z"), phone.headers)
    send("PUT", f"/reports/{other_session}", envelope(other, other_session), phone.headers)
    status, body = send("DELETE", "/reports", headers={**phone.headers, "X-Reporter-Id": mine})
    assert (status, body["deleted"]) == (200, 2)
    assert names(bucket) == [f"reports/{other}/2026-12-16-{other_session}.json"]
    # Never a whole-bucket delete.
    assert send("DELETE", "/reports", headers=phone.headers)[0] == 422
    assert len(names(bucket)) == 1


def test_a_moved_or_changed_object_does_not_decrypt():
    blob = crypto.encrypt(KEY, "reports/a/x.json", b"data")
    assert crypto.decrypt(KEY, "reports/a/x.json", blob) == b"data"
    for key, name, data in [(KEY, "reports/b/x.json", blob), (bytes(32), "reports/a/x.json", blob),
                            (KEY, "reports/a/x.json", blob[:-1] + b"?"), (KEY, "a", b"plain")]:
        with pytest.raises(crypto.CryptoError):
            crypto.decrypt(key, name, data)


def test_a_malformed_key_is_an_error(monkeypatch):
    for bad in ("c2hvcnQ=", "%%%"):
        monkeypatch.setenv("REPORTS_KEY", bad)
        with pytest.raises(crypto.CryptoError):
            crypto.key_from_env()


def test_pull_fetches_what_is_new_and_changed(bucket, phone, tmp_path):
    out = tmp_path / "out"
    (reporter, a), (_, b) = ids(), ids()
    send("PUT", f"/reports/{a}", envelope(reporter, a), phone.headers)
    assert len(pull(bucket, KEY, out)["new"]) == 1
    assert json.loads((out / reporter / f"2026-12-16-{a}.json").read_text()) == REPORT
    assert pull(bucket, KEY, out) == {"new": [], "gone": [], "failed": []}

    # One new, one sent again after more chat.
    send("PUT", f"/reports/{b}", envelope(reporter, b), phone.headers)
    send("PUT", f"/reports/{a}", envelope(reporter, a, {"chat": []}), phone.headers)
    assert len(pull(bucket, KEY, out)["new"]) == 2

    # Opted out: named, and only deleted here when asked.
    send("DELETE", "/reports", headers={**phone.headers, "X-Reporter-Id": reporter})
    assert len(pull(bucket, KEY, out)["gone"]) == 2
    assert (out / reporter / f"2026-12-16-{a}.json").exists()
    assert len(pull(bucket, KEY, out, prune=True)["gone"]) == 2
    assert not (out / reporter / f"2026-12-16-{a}.json").exists()
    assert not (out / reporter).exists()


def test_pull_reports_what_it_cannot_read(bucket, phone, tmp_path):
    reporter, session = ids()
    send("PUT", f"/reports/{session}", envelope(reporter, session), phone.headers)
    result = pull(bucket, bytes(32), tmp_path / "out")
    assert result["new"] == [] and "wrong key" in result["failed"][0]


def test_a_broken_cryptography_leaves_the_other_routes_alone():
    """It's compiled: in a runtime it wasn't built for it can't load (all routes were down, 2026-12-22)."""
    code = ("import sys; sys.modules['cryptography'] = None\n"
            "from runsteady_server.api import handle\n"
            "for path in ('/register', '/run-ended', '/run-received', '/coach'):\n"
            "    event = {'httpMethod': 'POST', 'path': path, 'headers': {}, 'body': '{}'}\n"
            "    print(handle(event, {})['statusCode'])")
    run = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, check=False)
    answers = [line for line in run.stdout.splitlines() if line.isdigit()]
    assert answers == ["401"] * 4, run.stderr  # they ran, and refused: no credentials
