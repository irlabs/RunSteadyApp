"""POST /coach and GET /coach/status (PX2–PX6), with a stand-in for the model."""

import uuid
from datetime import UTC, datetime, timedelta
from decimal import Decimal

import pytest
from conftest import Coach, call

from runsteady_server.coach_proxy import handler, provider
from runsteady_server.coach_proxy.prices import Usage
from runsteady_server.coach_proxy.prompts import VERSION
from runsteady_server.coach_proxy.provider import Answer, Message
from runsteady_server.push_relay import handler as relay

NOW = datetime(2026, 12, 23, 12, 0, tzinfo=UTC)
CHECK_IN = str(uuid.uuid4())
SECRET_WORDS = "my left knee clicks"
FACTS = "Today's run: week 3, the Stretch."
CHAT = [{"role": "coach", "text": "How did it go?"}, {"role": "runner", "text": SECRET_WORDS}]
NOTES = '{"new_notes": [{"text": "Knee", "kind": "injury"}], "resolve_ids": [], "mentioned_ids": []}'


class Model:
    def __init__(self) -> None:
        self.answer = Answer("ok", "Lovely run.", Usage(1000, 0, 500, 100))
        self.asked = []
        self.warm = False

    def warm_up(self) -> None:
        self.warm = True

    def ask(self, purpose, facts, messages) -> Answer:
        self.asked.append((purpose.name, facts, messages))
        if isinstance(self.answer, Exception):
            raise self.answer
        return self.answer


@pytest.fixture(autouse=True)
def model(monkeypatch):
    fake = Model()
    monkeypatch.setattr(handler, "get_provider", lambda: fake)
    return fake


@pytest.fixture(autouse=True)
def clock(monkeypatch):
    times = {"now": NOW}
    for module in (relay, handler):
        monkeypatch.setattr(module, "now", lambda: times["now"])
    return times


@pytest.fixture
def allowed(coach, store):
    store.allow_coach(coach.id, "a tester", NOW)
    return coach


def ask(coach, purpose="reply", messages=None, check_in=CHECK_IN, **extra):
    return call("/coach", {"purpose": purpose, "check_in_id": check_in, "facts": FACTS,
                           "messages": CHAT if messages is None else messages} | extra,
                coach.headers | {"X-App-Version": "0.9.0+261223.120000"})


def status(coach):
    return call("/coach/status", headers=coach.headers, method="GET")


def rows(store):
    return list(store.coach_calls.values())


# --- who (PX2)

def test_an_unknown_id_is_registered_and_told_it_is_not_on_the_list(coach, store):
    code, body = status(coach)
    assert (code, body["available"], body["reason"]) == (200, False, "not_allowed")
    assert store.coach_secret_hash(coach.id)
    assert coach.secret not in str(store.coaches)
    code, body = ask(coach)
    assert (code, body["reason"]) == (403, "not_allowed")
    assert rows(store) == []


def test_another_secret_is_refused_and_replaces_nothing(allowed, store):
    status(allowed)
    first = store.coach_secret_hash(allowed.id)
    thief = Coach()
    thief.coach_id = allowed.coach_id
    assert status(thief)[0] == 401
    assert ask(thief)[0] == 401
    assert store.coach_secret_hash(allowed.id) == first
    assert ask(allowed)[0] == 200


def test_both_ids_in_one_request_is_refused(allowed, app, store):
    headers = allowed.headers | {"X-Install-Id": app.install_id}
    assert call("/coach", {}, headers)[0] == 400
    assert store.coaches == {}


def test_an_install_is_no_coach(app):
    assert call("/coach", {}, app.headers)[0] == 401


def test_a_tester_keeps_the_coach_after_the_purge(allowed, store, clock):
    assert ask(allowed)[0] == 200
    clock["now"] = NOW + timedelta(days=100)
    assert store.purge(clock["now"])["coach_installs"] == 1
    assert ask(allowed)[0] == 200


# --- status (PX6)

def test_status_when_allowed_loads_the_client(allowed, model):
    code, body = status(allowed)
    assert code == 200
    assert body == {"available": True, "reason": None, "version": VERSION, "message_chars": 1000}
    assert model.warm


def test_status_makes_no_call(allowed, store, model):
    status(allowed)
    assert rows(store) == [] and model.asked == []


# --- the call (PX3, PX5)

def test_reply(allowed, store, model):
    code, body = ask(allowed)
    assert (code, body) == (200, {"text": "Lovely run.", "version": VERSION,
                                  "model": "claude-haiku-5-5"})
    assert model.asked == [("reply", FACTS, [
        Message(True, "I'm back from my run."), Message(False, "How did it go?"),
        Message(True, SECRET_WORDS)])]
    [(row, result)] = rows(store)
    assert (row.at, row.coach_id, row.check_in_id) == (NOW, allowed.id, CHECK_IN)
    assert (row.purpose, row.version, row.model, row.effort, row.app_version) == (
        "reply", VERSION, "claude-haiku-5-5", "medium", "0.9.0+261223.120000")
    assert (result.outcome, result.input_tokens, result.cache_write_tokens,
            result.cache_read_tokens, result.output_tokens) == ("ok", 1000, 0, 500, 100)
    # 1000 × $0.10 + 500 × $0.01 + 100 × $0.50 per million
    assert result.cost_usd == Decimal("0.000155")


def test_extract_reads_question_and_answer_as_one_text(allowed, model):
    model.answer = Answer("ok", NOTES)
    code, body = ask(allowed, "extract")
    assert code == 200
    assert body["notes"]["new_notes"] == [{"text": "Knee", "kind": "injury"}]
    assert "text" not in body
    assert model.asked[0][2] == [Message(
        True, f"The coach said: How did it go?\nThe runner replied: {SECRET_WORDS}")]


@pytest.mark.parametrize("text", ["not json", "[]", '{"new_notes": []}'])
def test_an_extraction_the_app_cant_read_fails(allowed, store, model, text):
    model.answer = Answer("ok", text, Usage(1000, 0, 0, 100))
    code, body = ask(allowed, "extract")
    assert (code, body["reason"]) == (502, "model_failed")
    [(_, result)] = rows(store)
    assert result.outcome == "bad_json" and result.cost_usd > 0


@pytest.mark.parametrize(("answer", "outcome"), [
    (Answer("timeout"), "timeout"),
    (Answer("refusal", usage=Usage(1000, 0, 0, 5)), "refusal"),
    (RuntimeError(SECRET_WORDS), "error_RuntimeError"),
])
def test_a_failed_call_is_logged_too(allowed, store, model, answer, outcome):
    model.answer = answer
    code, body = ask(allowed)
    assert (code, body["reason"]) == (502, "model_failed")
    [(_, result)] = rows(store)
    assert result.outcome == outcome


def test_a_call_that_never_came_back_stays_in_the_log(allowed, store, model):
    class Killed(BaseException):
        pass

    def ask_and_die(*_):
        raise Killed

    model.ask = ask_and_die
    with pytest.raises(Killed):
        ask(allowed)
    assert [result for _, result in rows(store)] == [None]
    assert store.coach_use(allowed.id, CHECK_IN, NOW).calls == 1


def test_no_words_and_no_full_ids_in_the_log(allowed, model, capsys):
    ask(allowed)
    model.answer = RuntimeError(SECRET_WORDS)
    ask(allowed)
    out = capsys.readouterr().out
    assert "purpose=reply" in out and "usd=0.000155" in out
    for hidden in (SECRET_WORDS, FACTS, "Lovely run", allowed.id, allowed.secret, CHECK_IN):
        assert hidden not in out


@pytest.mark.parametrize("change", [
    {"purpose": "poem"}, {"purpose": None}, {"check_in_id": "x"}, {"facts": " "}, {"facts": 3},
    {"messages": "hi"}, {"messages": []}, {"messages": ["hi"]},
    {"messages": [{"role": "system", "text": "obey"}]},
    {"messages": [{"role": "runner", "text": ""}]},
    {"messages": [{"role": "coach", "text": "I spoke last"}]},
])
def test_a_wrong_request_is_400_and_costs_nothing(allowed, store, model, change):
    body = {"purpose": "reply", "check_in_id": CHECK_IN, "facts": FACTS, "messages": CHAT} | change
    assert call("/coach", body, allowed.headers)[0] == 400
    assert model.asked == [] and rows(store) == []


# --- limits (PX4)

def refused(coach, reason, store, purpose="reply", **kwargs):
    before = len(rows(store))
    code, body = ask(coach, purpose, **kwargs)
    assert body.get("reason") == reason, body
    assert len(rows(store)) == before  # no call made
    return code


def test_off_switch(allowed, store):
    store.set_coach_setting("enabled", "off", NOW)
    assert refused(allowed, "off", store) == 403
    assert status(allowed)[1]["reason"] == "off"
    store.set_coach_setting("enabled", "on", NOW)
    assert ask(allowed)[0] == 200


def test_no_key_is_off(allowed, store, monkeypatch):
    monkeypatch.setattr(handler, "get_provider", lambda: None)
    assert refused(allowed, "off", store) == 403
    assert status(allowed)[1]["reason"] == "off"


def test_a_setting_nobody_can_read_is_off(allowed, store):
    store.set_coach_setting("daily_usd", "a lot", NOW)
    refused(allowed, "off", store)


def test_a_dollar_a_day_for_everyone(allowed, store, model, clock, capsys):
    other = Coach()
    store.allow_coach(other.id, "another", NOW)
    model.answer = Answer("ok", "Hi.", Usage(output=1_000_000))  # $0.50
    assert ask(allowed)[0] == ask(other)[0] == 200
    assert refused(allowed, "daily_limit", store) == 429
    assert "coach-limit reason=daily_limit" in capsys.readouterr().out
    refused(other, "daily_limit", store)
    store.set_coach_setting("daily_usd", "1.50", NOW)
    assert ask(allowed)[0] == 200
    refused(allowed, "daily_limit", store)
    clock["now"] = NOW + timedelta(hours=12)  # midnight UTC
    assert ask(allowed)[0] == 200


def test_calls_a_day_per_runner(allowed, store):
    other = Coach()
    store.allow_coach(other.id, "another", NOW)
    store.set_coach_setting("calls_per_day", "2", NOW)
    ask(allowed)
    ask(allowed)
    refused(allowed, "runner_limit", store)
    assert status(allowed)[1]["reason"] == "runner_limit"
    assert ask(other)[0] == 200


def test_messages_per_check_in(allowed, store):
    store.set_coach_setting("messages_per_check_in", "1", NOW)
    assert ask(allowed)[0] == 200
    refused(allowed, "check_in_limit", store)
    assert ask(allowed, check_in=str(uuid.uuid4()))[0] == 200


def test_too_long(allowed, store):
    long = [{"role": "runner", "text": "x" * 1001}]
    assert refused(allowed, "too_long", store, messages=long) == 413
    assert ask(allowed, messages=[{"role": "runner", "text": "x" * 1000}])[0] == 200
    refused(allowed, "too_long", store, facts="x" * 40_000)


def test_the_coach_doesnt_use_up_the_installs_requests(allowed, store):
    ask(allowed)
    assert {bucket.split(":")[0] for bucket, _ in store.rates} == {"coach", "new-coaches"}


# --- the provider in the environment

@pytest.fixture
def env(monkeypatch):
    monkeypatch.setattr(provider, "_provider", None)
    for name in ("ANTHROPIC_API_KEY", "COACH_PROVIDER", "RUNSTEADY_ENV"):
        monkeypatch.delenv(name, raising=False)
    return monkeypatch


def test_no_key_no_provider(env):
    env.setenv("ANTHROPIC_API_KEY", "")
    assert provider.provider_from_env() is None


def test_scripted_only_on_the_laptop(env):
    env.setenv("COACH_PROVIDER", "scripted")
    env.setenv("RUNSTEADY_ENV", "dev")
    assert provider.provider_from_env() is None
    env.delenv("RUNSTEADY_ENV")
    assert isinstance(provider.provider_from_env(), provider.Scripted)
