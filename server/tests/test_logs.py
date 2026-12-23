"""scripts/logs (DA6): the server's log lines from Cockpit (Loki), without Scaleway's wrapping."""

import json
import re
import subprocess
from datetime import UTC, datetime, timedelta

import httpx
import pytest

from runsteady_server import logs

NOW = datetime(2026, 12, 23, 16, 0, tzinfo=UTC)
AT = 1798041407938120676  # 2026-12-23T15:56:47Z


def answer(*streams) -> dict:
    """As Loki's query_range: (function, [(ns, line), ...]) per stream."""
    return {"status": "success", "data": {"resultType": "streams", "result": [
        {"stream": {"resource_name": f"runsteadydevgqz4idsc-{fn}"},
         "values": [[str(ns), line] for ns, line in values]}
        for fn, values in streams]}}


def client(reply, seen=None):
    def handler(request):
        if seen is not None:
            seen.append(request)
        return reply if isinstance(reply, httpx.Response) else httpx.Response(200, json=reply)
    return httpx.Client(transport=httpx.MockTransport(handler))


def test_query_searches_the_message_not_the_instance_name():
    """`push` would match every line of the function push-cron."""
    query = logs.logql("dev", None, "push")
    assert query.startswith('{resource_type="serverless_function", resource_name=~"runsteady-?dev.*"}')
    assert query.index("line_format") < query.index('|~ "push"')


def test_query_for_one_function_and_environment():
    assert 'resource_name=~"runsteady-?prod.*-push-cron"}' in logs.logql("prod", "push-cron", None)


def test_text_is_quoted():
    assert logs.logql("dev", None, 'a"} | b\\d é').endswith(r'|~ "a\"} | b\\d é"')


def test_runtime_noise_is_left_out_unless_asked_for():
    assert "source=core" in logs.logql("dev", None, None)
    assert "source=core" not in logs.logql("dev", None, None, everything=True)


@pytest.mark.parametrize("raw, noise", [
    ("DEBUG - Function Triggered: / source=core", True),
    (r'DEBUG - 127.0.0.1 - - [x] \"POST / HTTP/1.1\" 200 125 \"-\" source=user', True),
    (r'DEBUG - 127.0.0.1 - - [x] \"GET /x HTTP/1.1\" 404 13 \"-\" source=user', True),
    (r'DEBUG - 127.0.0.1 - - [x] \"POST / HTTP/1.1\" 500 13 \"-\" source=user', False),
    ("DEBUG - [x] [8] [INFO] Starting gunicorn 23.0.0 source=user", True),
    ("DEBUG - [x] [8] [CRITICAL] WORKER TIMEOUT source=user", False),
    ("DEBUG - push run=a status=200 reason=- source=user", False),
])
def test_what_counts_as_noise(raw, noise):
    """A crash stays, also when it killed the worker before our own `error` line."""
    assert bool(re.search("|".join(logs._NOISE), raw)) == noise


@pytest.mark.parametrize("text, expected", [
    ("90m", timedelta(minutes=90)), ("6h", timedelta(hours=6)), ("7d", timedelta(days=7))])
def test_since(text, expected):
    assert logs.duration(text) == expected


@pytest.mark.parametrize("text", ["", "6", "h", "-1h", "0h", "8d", "1w"])
def test_since_refuses_what_cockpit_doesnt_keep(text):
    with pytest.raises(ValueError):
        logs.duration(text)


def test_fetch_sorts_all_functions_by_time_and_sends_the_token_as_a_header():
    seen = []
    reply = answer(
        ("api", [(AT, "DEBUG - push run=a status=200 source=user stream=stdout")]),
        ("push-cron", [(AT + 5, "DEBUG - cron reminders=1 source=user stream=stdout"),
                       (AT - 5, "DEBUG - cron reminders=0 source=user stream=stdout")]))
    lines = logs.fetch(client(reply, seen), "tok", "{q}", NOW - timedelta(hours=1), 100)
    assert [(line.function, line.text) for line in lines] == [
        ("push-cron", "cron reminders=0"), ("api", "push run=a status=200"),
        ("push-cron", "cron reminders=1")]
    (request,) = seen
    assert request.headers["x-token"] == "tok" and "tok" not in str(request.url)
    assert request.url.params["query"] == "{q}" and request.url.params["limit"] == "100"
    assert request.url.params["start"] == str(int((NOW - timedelta(hours=1)).timestamp()) * 10**9)


@pytest.mark.parametrize("raw, text", [
    ("DEBUG - push run=a source=user stream=stdout", "push run=a"),
    ("INFO  - started source=core stream=stdout", "started"),
    ("ERROR - boom source=user stream=stderr", "ERROR - boom"),
    ("no wrapping at all", "no wrapping at all"),
    ("DEBUG - \x1b[2Jcleared source=user stream=stdout", "\ufffd[2Jcleared"),  # no terminal codes
])
def test_clean(raw, text):
    assert logs.clean(raw) == text


@pytest.mark.parametrize("status", [401, 403])
def test_a_refused_token_says_so(status):
    with pytest.raises(logs.LogsError, match="token"):
        logs.fetch(client(httpx.Response(status, text="no")), "tok", "{q}", NOW, 1)


def test_a_failed_query_shows_lokis_answer():
    with pytest.raises(logs.LogsError, match="400.*parse error"):
        logs.fetch(client(httpx.Response(400, text="parse error at line 1")), "tok", "{q}", NOW, 1)


def test_a_missing_token_says_how_to_save_one(monkeypatch):
    monkeypatch.setattr(subprocess, "run",
                        lambda *a, **k: subprocess.CompletedProcess(a, 44, "", "not found"))
    with pytest.raises(logs.LogsError, match="security add-generic-password"):
        logs.token()


def test_main_prints_lines_and_says_when_there_were_more(monkeypatch, capsys):
    monkeypatch.setattr(logs, "token", lambda: "tok")
    reply = answer(("api", [(AT, "DEBUG - push run=a source=user stream=stdout")]))
    monkeypatch.setattr(logs, "new_client", lambda: client(json.loads(json.dumps(reply))))
    assert logs.main(["push", "--since", "2h", "--limit", "1"]) == 0
    out, err = capsys.readouterr()
    assert out.rstrip().endswith("api        push run=a")
    assert "--limit" in err
    assert "tok" not in out + err
