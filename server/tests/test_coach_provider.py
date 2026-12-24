"""What goes to the Claude API and how its answers are read, on a fake connection."""

import json
import subprocess
import sys

import httpx
import pytest

from runsteady_server.coach_proxy import provider
from runsteady_server.coach_proxy.prices import Usage
from runsteady_server.coach_proxy.prompts import PURPOSES
from runsteady_server.coach_proxy.provider import Claude, Message

CHAT = [Message(True, "Hi"), Message(False, "How was it?"), Message(True, "Fine")]


class API:
    def __init__(self) -> None:
        self.requests = []
        self.reply = self.message("Well done.")
        self.headers = {"retry-after": "0"}

    @staticmethod
    def message(text, stop_reason="end_turn", thinking=True):
        blocks = [{"type": "thinking", "thinking": "", "signature": "s"}] if thinking else []
        blocks += [{"type": "text", "text": text}] if text is not None else []
        return 200, {"id": "msg_1", "type": "message", "role": "assistant",
                     "model": "claude-haiku-5-5", "content": blocks, "stop_reason": stop_reason,
                     "stop_sequence": None,
                     "usage": {"input_tokens": 700, "cache_creation_input_tokens": None,
                               "cache_read_input_tokens": 600, "output_tokens": 90}}

    def __call__(self, request):
        self.requests.append(request)
        if isinstance(self.reply, Exception):
            raise self.reply
        status, body = self.reply
        return httpx.Response(status, json=body, headers=self.headers)


@pytest.fixture
def api(monkeypatch):
    monkeypatch.setattr(provider, "RETRY_WAIT", 0)
    return API()


@pytest.fixture
def claude(api):
    return Claude("test-key", httpx.MockTransport(api))


def test_the_request(api, claude):
    answer = claude.ask(PURPOSES["reply"], "The facts.", CHAT)
    assert (answer.outcome, answer.text) == ("ok", "Well done.")
    assert answer.usage == Usage(700, 0, 600, 90)
    [request] = api.requests
    assert str(request.url) == "https://api.anthropic.com/v1/messages"
    assert request.headers["authorization"] == "Bearer test-key"
    assert request.headers["anthropic-version"] == "2026-10-21"
    body = json.loads(request.content)
    assert (body["model"], body["max_tokens"]) == ("claude-haiku-5-5", 4000)
    assert body["output_config"] == {"effort": "medium"}
    # Instructions first and cached, the facts after them.
    assert body["system"] == [
        {"type": "text", "text": PURPOSES["reply"].instructions,
         "cache_control": {"type": "ephemeral"}},
        {"type": "text", "text": "The facts."}]
    assert body["messages"] == [{"role": "user", "content": "Hi"},
                                {"role": "assistant", "content": "How was it?"},
                                {"role": "user", "content": "Fine"}]


def test_extraction_asks_for_json(api, claude):
    claude.ask(PURPOSES["extract"], "Open notes: (none)", CHAT[-1:])
    body = json.loads(api.requests[0].content)
    assert body["output_config"]["format"] == {"type": "json_schema",
                                               "schema": PURPOSES["extract"].schema}


@pytest.mark.parametrize("stop_reason", ["max_tokens", "refusal", "schema_enforcement_failed"])
def test_an_unfinished_answer_isnt_used_but_did_cost(api, claude, stop_reason):
    api.reply = api.message("Half an ans", stop_reason)
    answer = claude.ask(PURPOSES["reply"], "f", CHAT)
    assert (answer.outcome, answer.text, answer.usage.output) == (stop_reason, "", 90)


def test_only_thinking_is_no_answer(api, claude):
    api.reply = api.message(None)
    assert claude.ask(PURPOSES["reply"], "f", CHAT).outcome == "empty"


@pytest.mark.parametrize(("reply", "outcome"), [
    ((529, {"type": "error", "error": {"type": "overloaded_error", "message": "x"}}), "http_529"),
    ((401, {"type": "error", "error": {"type": "authentication_error", "message": "x"}}), "http_401"),
    (httpx.ReadTimeout("slow"), "timeout"),
    (httpx.ConnectError("down"), "no_connection"),
])
def test_failures(api, claude, reply, outcome):
    api.reply = reply
    assert claude.ask(PURPOSES["reply"], "f", CHAT).outcome == outcome
    assert len(api.requests) == (1 if outcome == "http_401" else 2)  # one retry where it can help


def test_extraction_doesnt_retry(api, claude):
    api.reply = httpx.ReadTimeout("slow")
    assert claude.ask(PURPOSES["extract"], "f", CHAT).outcome == "timeout"
    assert len(api.requests) == 1


@pytest.mark.parametrize(("status", "headers", "tries"), [
    (429, {"retry-after": "0"}, 2),
    (429, {"retry-after": "60"}, 1),  # longer than a runner waits
    (500, {"x-should-retry": "false"}, 1),
    (400, {"x-should-retry": "true"}, 2),
    (503, {"retry-after": "Thu, 24 Dec 2026 10:00:00 GMT"}, 2),
])
def test_when_to_retry(api, claude, status, headers, tries):
    api.reply, api.headers = (status, {}), headers
    assert claude.ask(PURPOSES["reply"], "f", CHAT).outcome == f"http_{status}"
    assert len(api.requests) == tries


@pytest.mark.parametrize("body", [[], {}, {"content": [], "stop_reason": "end_turn"}])
def test_an_answer_in_another_shape(api, claude, body):
    api.reply = 200, body
    assert claude.ask(PURPOSES["reply"], "f", CHAT).outcome == "bad_response"


def test_the_sdk_stays_out():
    """Loading it took 32 s on the function."""
    code = "import runsteady_server.api, sys; sys.exit('anthropic' in sys.modules or 'pydantic' in sys.modules)"
    assert subprocess.run([sys.executable, "-c", code], check=False).returncode == 0
