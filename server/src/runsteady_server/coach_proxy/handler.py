"""Coach proxy (LAUNCH C1, TASKS Phase PX): the app's only way to the model. Every route needs a coach
id (auth.py `require_coach`), which has nothing to do with the push install id.

- GET /coach/status  the check-in opened: {available, reason, version, message_chars}. Also wakes the
                     function, the database and the model client while the runner taps the questions.
- POST /coach        one call to the model: {purpose, check_in_id, facts, messages: [{role, text}]},
                     purpose `wrap-up`, `reply` or `extract`, role `runner` or `coach`.
                     Answers {text} or, for `extract`, {notes}; plus {version, model}.
                     Refused: {error, reason} with a reason from limits.py.

The model's key lives only here (a secret environment variable). Instructions, model and effort:
prompts.py. Every call leaves a row in `coach_calls`: ids, tokens, cost. Never chat or prompt text in
the database or the logs, and no exception message either: it could quote them.
"""

import json
import time
import uuid
from dataclasses import dataclass

from .. import usage as app_usage
from ..auth import require_coach
from ..http import Event, HTTPError, Response, Route, json_body, json_response
from ..push_relay.handler import log, now, short, with_store
from ..store import CoachCall, CoachResult, RelayStore
from . import limits, prices
from .prompts import EXTRACT, PURPOSES, REPLY, VERSION, Purpose
from .provider import OK, Answer, Message, Provider, provider_from_env

# The check-in starts with the app's own question; the model wants the runner to speak first.
OPENING = Message(True, "I'm back from my run.")


def get_provider() -> Provider | None:
    return provider_from_env()


@dataclass(frozen=True)
class CoachRequest:
    purpose: Purpose
    check_in_id: str
    facts: str
    messages: list[Message]


def _text(value: object, field: str) -> str:
    if not isinstance(value, str) or not value.strip():
        raise HTTPError(400, f"{field} must be text")
    return value


def _parse(body: dict) -> CoachRequest:
    purpose = PURPOSES.get(str(body.get("purpose")))
    if purpose is None:
        raise HTTPError(400, f"purpose must be one of {sorted(PURPOSES)}")
    try:
        check_in_id = str(uuid.UUID(str(body.get("check_in_id", ""))))
    except ValueError as e:
        raise HTTPError(400, "check_in_id must be a UUID") from e
    raw = body.get("messages")
    if not isinstance(raw, list):
        raise HTTPError(400, "messages must be a list")
    messages = []
    for m in raw:
        if not isinstance(m, dict) or m.get("role") not in ("runner", "coach"):
            raise HTTPError(400, "a message needs a role, runner or coach, and a text")
        messages.append(Message(m["role"] == "runner", _text(m.get("text"), "a message's text")))
    # The model answers the runner; after its own words it would only go on talking.
    if not messages or not messages[-1].from_runner:
        raise HTTPError(400, "the last message must be the runner's")
    return CoachRequest(purpose, check_in_id, _text(body.get("facts"), "facts"), messages)


def _check_length(request: CoachRequest, allowed: limits.Settings) -> None:
    longest = max(len(m.text) for m in request.messages if m.from_runner)
    total = len(request.facts) + sum(len(m.text) for m in request.messages)
    if longest > allowed.message_chars or total > limits.TOTAL_CHARS:
        raise limits.Refused(413, limits.TOO_LONG)


def _for_model(request: CoachRequest) -> list[Message]:
    if request.purpose.name == EXTRACT:
        # A question and its answer to read, not a chat to go on with.
        return [Message(True, "\n".join(
            f"The {'runner replied' if m.from_runner else 'coach said'}: {m.text}"
            for m in request.messages))]
    return [OPENING, *request.messages]


def _notes(text: str) -> dict | None:
    """The extraction, or None when it isn't what the app can read."""
    try:
        notes = json.loads(text)
    except ValueError:
        return None
    lists = ("new_notes", "resolve_ids", "mentioned_ids")
    ok = isinstance(notes, dict) and all(isinstance(notes.get(k), list) for k in lists)
    return notes if ok else None


@with_store
def _status(event: Event, store: RelayStore) -> Response:
    coach_id = require_coach(event, store, now())
    provider = get_provider()
    reason, message_chars = None, limits.Settings().message_chars
    try:
        message_chars = limits.check(store, coach_id, now(),
                                     has_model=provider is not None).message_chars
    except limits.Refused as e:
        reason = e.reason
    log("coach-status", coach=short(coach_id), reason=reason or "-")
    if reason is None:
        store.close()  # loading the client can take seconds
        provider.warm_up()
    return json_response(200, {"available": reason is None, "reason": reason, "version": VERSION,
                               "message_chars": message_chars})


@with_store
def _coach(event: Event, store: RelayStore) -> Response:
    t = now()
    coach_id = require_coach(event, store, t)
    request = _parse(json_body(event))
    purpose, provider = request.purpose, get_provider()
    allowed = limits.check(store, coach_id, t, has_model=provider is not None,
                           check_in_id=request.check_in_id, replying=purpose.name == REPLY)
    _check_length(request, allowed)

    # Before the call, so one that the platform stops halfway is in the log and counts for the limits.
    call_id = str(uuid.uuid4())
    store.start_coach_call(CoachCall(
        call_id, t, coach_id, request.check_in_id, purpose.name, VERSION, purpose.model,
        purpose.effort, app_usage.app_version(event)))
    store.close()  # opens again below: Serverless SQL drops a connection that waits for the model

    start = time.monotonic()
    notes = None
    try:
        answer = provider.ask(purpose, request.facts, _for_model(request))
    except Exception as e:  # noqa: BLE001  (whatever it is, the row gets its outcome)
        answer = Answer(f"error_{type(e).__name__}")
    if answer.outcome == OK and purpose.schema and (notes := _notes(answer.text)) is None:
        answer = Answer("bad_json", usage=answer.usage)
    ms = round((time.monotonic() - start) * 1000)
    used = answer.usage
    usd = prices.cost(purpose.model, used)
    log("coach", coach=short(coach_id), check_in=short(request.check_in_id), purpose=purpose.name,
        outcome=answer.outcome, version=VERSION, ms=ms, tokens_in=used.prompt,
        cached=used.cache_read, tokens_out=used.output, usd=f"{usd:.6f}")
    try:
        store.finish_coach_call(call_id, CoachResult(
            answer.outcome, ms, usd, used.input, used.cache_write, used.cache_read, used.output))
    except Exception as e:  # noqa: BLE001  (the runner still gets the answer; the log has the cost)
        log("coach-row", call=short(call_id), error=type(e).__name__)
    if answer.outcome != OK:
        raise HTTPError(502, "the model gave no answer", limits.MODEL_FAILED)
    content = {"notes": notes} if purpose.schema else {"text": answer.text}
    return json_response(200, {**content, "version": VERSION, "model": purpose.model})


ROUTES: dict[tuple[str, str], Route] = {
    ("GET", "/coach/status"): _status,
    ("POST", "/coach"): _coach,
}
