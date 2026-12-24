"""What goes to the Claude API and how its answers are read, with the real SDK on a fake connection."""

import json

import httpx2
import pytest

from runsteady_server.coach_proxy.prices import Usage
from runsteady_server.coach_proxy.prompts import PURPOSES
from runsteady_server.coach_proxy.provider import Claude, Message

CHAT = [Message(True, "Hi"), Message(False, "How was it?"), Message(True, "Fine")]


class API:
    def __init__(self) -> None:
        self.requests = []
        self.reply = self.message("Well done.")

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
        return httpx2.Response(status, json=body, headers={"retry-after-ms": "1"})


@pytest.fixture
def api():
    return API()


@pytest.fixture
def claude(api):
    return Claude("test-key", httpx2.Client(transport=httpx2.MockTransport(api)))


def test_the_request(api, claude, monkeypatch):
    monkeypatch.setenv("ANTHROPIC_BASE_URL", "https://elsewhere.test")
    answer = claude.ask(PURPOSES["reply"], "The facts.", CHAT)
    assert (answer.outcome, answer.text) == ("ok", "Well done.")
    assert answer.usage == Usage(700, 0, 600, 90)
    [request] = api.requests
    assert str(request.url) == "https://api.anthropic.com/v1/messages"
    assert request.headers["authorization"] == "Bearer test-key"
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
    (httpx2.ReadTimeout("slow"), "timeout"),
    (httpx2.ConnectError("down"), "no_connection"),
])
def test_failures(api, claude, reply, outcome):
    api.reply = reply
    assert claude.ask(PURPOSES["reply"], "f", CHAT).outcome == outcome
    assert len(api.requests) == (1 if outcome == "http_401" else 2)  # one retry where it can help


def test_extraction_doesnt_retry(api, claude):
    api.reply = httpx2.ReadTimeout("slow")
    assert claude.ask(PURPOSES["extract"], "f", CHAT).outcome == "timeout"
    assert len(api.requests) == 1
