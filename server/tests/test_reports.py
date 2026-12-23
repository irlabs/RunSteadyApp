import base64
import gzip
import json
import os
import subprocess
import sys
import uuid

import pytest
from conftest import App, call, make_event
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from runsteady_server.api import handle
from runsteady_server.reports import crypto, keys
from runsteady_server.reports.bucket import FolderBucket
from runsteady_server.reports.pull import pull, reencrypt

OLD_KEY = bytes(range(32))
PRIVATE = keys.PrivateKey.generate()
RING = keys.Keyring([PRIVATE])
REPORT = {"schemaVersion": 1, "chat": [{"role": "runner", "text": "Knie doet pijn ☹"}]}


@pytest.fixture
def bucket(tmp_path, monkeypatch) -> FolderBucket:
    monkeypatch.delenv("REPORTS_BUCKET", raising=False)
    monkeypatch.setenv("REPORTS_DIR", str(tmp_path / "bucket"))
    use_public_key(monkeypatch, tmp_path, PRIVATE.public_text())
    return FolderBucket(tmp_path / "bucket")


def use_public_key(monkeypatch, folder, text: str) -> None:
    path = folder / "public_key.txt"
    path.write_text(text)
    monkeypatch.setattr(crypto, "PUBLIC_KEY_FILE", path)


def old_format(name: str, data: bytes) -> bytes:
    """As the server stored reports until DR12."""
    nonce = os.urandom(12)
    return b"RSR1" + nonce + AESGCM(OLD_KEY).encrypt(nonce, data, name.encode())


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
    assert json.loads(gzip.decompress(RING.decrypt(name, blob))) == REPORT
    # The push install's id is nowhere near it.
    assert phone.id not in name


def test_sending_again_overwrites(bucket, phone):
    reporter, session = ids()
    for text in ("first", "second"):
        send("PUT", f"/reports/{session}", envelope(reporter, session, {"t": text}), phone.headers)
    [name] = names(bucket)
    assert json.loads(gzip.decompress(RING.decrypt(name, bucket.get(name)))) == {"t": "second"}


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


def test_no_bucket_is_a_5xx_so_the_phone_keeps_its_reports(monkeypatch, phone):
    for name in ("REPORTS_BUCKET", "REPORTS_DIR"):
        monkeypatch.delenv(name, raising=False)
    reporter, session = ids()
    assert send("PUT", f"/reports/{session}", envelope(reporter, session), phone.headers)[0] == 503


def test_no_public_key_is_a_5xx_too_but_opting_out_still_works(bucket, phone, monkeypatch, tmp_path):
    reporter, session = ids()
    send("PUT", f"/reports/{session}", envelope(reporter, session), phone.headers)
    monkeypatch.setattr(crypto, "PUBLIC_KEY_FILE", tmp_path / "none.txt")
    assert send("PUT", f"/reports/{session}", envelope(reporter, session), phone.headers)[0] == 503
    assert send("DELETE", "/reports", headers={**phone.headers, "X-Reporter-Id": reporter})[0] == 200
    assert names(bucket) == []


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
    name = "reports/a/x.json"
    blob = crypto.encrypt(PRIVATE.public_raw(), name, b"data")
    assert RING.decrypt(name, blob) == b"data"
    for other_name, changed in [("reports/b/x.json", blob), (name, blob[:-1] + bytes([blob[-1] ^ 1])),
                                (name, blob[:20]), (name, b"RSR2"), (name, b""), (name, b"plain")]:
        with pytest.raises(crypto.CryptoError):
            RING.decrypt(other_name, changed)


def test_the_key_id_finds_the_right_private_key():
    """After a key change both keys are in the folder: old and new reports open."""
    newer = keys.PrivateKey.generate()
    first = crypto.encrypt(PRIVATE.public_raw(), "x", b"first")
    second = crypto.encrypt(newer.public_raw(), "x", b"second")
    ring = keys.Keyring([PRIVATE, newer])
    assert (ring.decrypt("x", first), ring.decrypt("x", second)) == (b"first", b"second")
    with pytest.raises(crypto.CryptoError, match=newer.key_id.hex()):
        RING.decrypt("x", second)
    # The id is authenticated too: relabelled, it doesn't open.
    with pytest.raises(crypto.CryptoError):
        ring.decrypt("x", first[:4] + newer.key_id + first[12:])


def test_old_reports_open_with_the_old_key_only():
    blob = old_format("x", b"data")
    assert keys.Keyring([PRIVATE], old_key=OLD_KEY).decrypt("x", blob) == b"data"
    for ring in (RING, keys.Keyring([PRIVATE], old_key=bytes(32))):
        with pytest.raises(crypto.CryptoError):
            ring.decrypt("x", blob)


def test_a_malformed_old_key_is_an_error():
    assert keys.old_key("") is None
    assert keys.old_key(base64.b64encode(OLD_KEY).decode()) == OLD_KEY
    for bad in ("c2hvcnQ=", "%%%"):
        with pytest.raises(crypto.CryptoError):
            keys.old_key(bad)


def test_a_malformed_public_key_is_an_error_not_an_unreadable_report(bucket, phone, monkeypatch,
                                                                     tmp_path):
    for bad in ("c2hvcnQ=", "%%%", base64.b64encode(b"\xff" * 1216).decode()):
        use_public_key(monkeypatch, tmp_path, bad)
        with pytest.raises(crypto.CryptoError):
            crypto.check_encryption()
        reporter, session = ids()
        with pytest.raises(crypto.CryptoError):  # Scaleway makes it a 500: the phone retries
            send("PUT", f"/reports/{session}", envelope(reporter, session), phone.headers)
    assert names(bucket) == []


def test_health_fails_when_reports_cant_be_encrypted(bucket, monkeypatch, tmp_path, capsys):
    """deploy/deploy stops on it: the runtime's OpenSSL may not know ML-KEM."""
    assert send("GET", "/health")[0] == 200
    use_public_key(monkeypatch, tmp_path, "%%%")
    assert send("GET", "/health")[0] == 503
    assert "encryption=failed" in capsys.readouterr().out


def test_a_new_key_is_saved_privately_and_never_overwritten(tmp_path, monkeypatch):
    folder, public = tmp_path / "config", tmp_path / "public_key.txt"
    path = keys.create(folder, public)
    assert (path.stat().st_mode & 0o777, folder.stat().st_mode & 0o777) == (0o600, 0o700)
    monkeypatch.setattr(crypto, "PUBLIC_KEY_FILE", public)
    raw = crypto.public_key()
    [saved] = keys.load(folder)
    assert saved.public_raw() == raw
    assert keys.Keyring([saved]).decrypt("x", crypto.encrypt(raw, "x", b"data")) == b"data"
    # Nothing private in the file that is committed.
    assert path.read_text().strip() not in public.read_text()
    # A second key is a deliberate change, and leaves the first.
    with pytest.raises(FileExistsError):
        keys.create(folder, public)
    assert keys.create(folder, public, replace=True) != path
    assert len(keys.load(folder)) == 2


def test_a_damaged_private_key_file_is_an_error(tmp_path):
    (tmp_path / "reports-0011223344556677.key").write_text("c2hvcnQ=")
    with pytest.raises(crypto.CryptoError, match="reports-0011223344556677.key"):
        keys.load(tmp_path)


def test_reencrypt_changes_only_old_reports(bucket):
    old, new = "reports/a/old.json", "reports/a/new.json"
    bucket.put(old, old_format(old, b"old"))
    bucket.put(new, crypto.encrypt(PRIVATE.public_raw(), new, b"new"))
    untouched = bucket.get(new)
    ring = keys.Keyring([PRIVATE], old_key=OLD_KEY)
    assert reencrypt(bucket, ring, PRIVATE.public_raw()) == {"changed": [old], "failed": []}
    assert RING.decrypt(old, bucket.get(old)) == b"old"  # without the old key
    assert bucket.get(new) == untouched
    assert reencrypt(bucket, ring, PRIVATE.public_raw()) == {"changed": [], "failed": []}


def test_reencrypt_never_writes_what_it_cannot_read_back(bucket):
    name = "reports/a/old.json"
    bucket.put(name, old_format(name, b"old"))
    before = bucket.get(name)
    stranger = keys.PrivateKey.generate().public_raw()
    for ring, public in [(RING, PRIVATE.public_raw()),  # no old key
                         (keys.Keyring([PRIVATE], old_key=OLD_KEY), stranger)]:  # private key missing
        result = reencrypt(bucket, ring, public)
        assert result["changed"] == [] and len(result["failed"]) == 1
        assert bucket.get(name) == before


def test_pull_fetches_what_is_new_and_changed(bucket, phone, tmp_path):
    out = tmp_path / "out"
    (reporter, a), (_, b) = ids(), ids()
    send("PUT", f"/reports/{a}", envelope(reporter, a), phone.headers)
    assert len(pull(bucket, RING, out)["new"]) == 1
    assert json.loads((out / reporter / f"2026-12-16-{a}.json").read_text()) == REPORT
    assert pull(bucket, RING, out) == {"new": [], "gone": [], "failed": []}

    # One new, one sent again after more chat.
    send("PUT", f"/reports/{b}", envelope(reporter, b), phone.headers)
    send("PUT", f"/reports/{a}", envelope(reporter, a, {"chat": []}), phone.headers)
    assert len(pull(bucket, RING, out)["new"]) == 2

    # Opted out: named, and only deleted here when asked.
    send("DELETE", "/reports", headers={**phone.headers, "X-Reporter-Id": reporter})
    assert len(pull(bucket, RING, out)["gone"]) == 2
    assert (out / reporter / f"2026-12-16-{a}.json").exists()
    assert len(pull(bucket, RING, out, prune=True)["gone"]) == 2
    assert not (out / reporter / f"2026-12-16-{a}.json").exists()
    assert not (out / reporter).exists()


def test_pull_reports_what_it_cannot_read(bucket, phone, tmp_path):
    reporter, session = ids()
    send("PUT", f"/reports/{session}", envelope(reporter, session), phone.headers)
    result = pull(bucket, keys.Keyring([]), tmp_path / "out")
    assert result["new"] == [] and PRIVATE.key_id.hex() in result["failed"][0]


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
