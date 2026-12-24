"""The model behind the coach (PX5). One small interface, so an EU model (C3) can take its place.

`/coach/status` sets up the client while the runner taps through the questions.
"""

import os
import time
from dataclasses import dataclass, field
from typing import Protocol

import httpx

from .prices import Usage
from .prompts import Purpose

OK = "ok"
API = "https://api.anthropic.com/v1/messages"
API_VERSION = "2026-10-21"
RETRY_WAIT = 0.5  # seconds
MAX_WAIT = 5.0


@dataclass(frozen=True)
class Message:
    from_runner: bool
    text: str


@dataclass(frozen=True)
class Answer:
    """`outcome` is OK or a short word for the call log: refusal, max_tokens, timeout, http_529, …
    Text only with OK. A failed call can still have cost tokens."""
    outcome: str
    text: str = ""
    usage: Usage = field(default_factory=Usage)


class Provider(Protocol):
    def warm_up(self) -> None: ...
    def ask(self, purpose: Purpose, facts: str, messages: list[Message]) -> Answer: ...


class Claude:
    """The Messages API over httpx. Not the `anthropic` SDK: loading it took 32 s on the function (2026-12-24)."""

    def __init__(self, api_key: str, transport: httpx.BaseTransport | None = None) -> None:
        self._headers = {"authorization": f"Bearer {api_key}", "anthropic-version": API_VERSION}
        self._transport = transport  # tests
        self._client: httpx.Client | None = None

    def warm_up(self) -> None:
        if self._client is None:
            self._client = httpx.Client(headers=self._headers, transport=self._transport)

    def ask(self, purpose: Purpose, facts: str, messages: list[Message]) -> Answer:
        self.warm_up()
        output: dict = {"effort": purpose.effort}
        if purpose.schema:
            output["format"] = {"type": "json_schema", "schema": purpose.schema}
        body = {
            "model": purpose.model,
            "max_tokens": purpose.max_tokens,
            "system": [
                # The same for everyone, so cached (once it's long enough for the model to cache).
                {"type": "text", "text": purpose.instructions,
                 "cache_control": {"type": "ephemeral"}},
                {"type": "text", "text": facts},
            ],
            "messages": [{"role": "user" if m.from_runner else "assistant", "content": m.text}
                         for m in messages],
            "output_config": output,
        }
        for left in range(purpose.retries, -1, -1):
            answer, wait = self._try(body, purpose.timeout)
            if wait is None or not left:
                break
            time.sleep(wait)
        return answer

    def _try(self, body: dict, timeout: float) -> tuple[Answer, float | None]:
        """The answer, and after how many seconds another try may help (None: it won't)."""
        try:
            response = self._client.post(API, json=body, timeout=timeout)
        except httpx.TimeoutException:
            return Answer("timeout"), RETRY_WAIT
        except httpx.TransportError:
            return Answer("no_connection"), RETRY_WAIT
        if response.status_code != 200:
            return Answer(f"http_{response.status_code}"), _retry_wait(response)
        return _read(response), None


def _retry_wait(response: httpx.Response) -> float | None:
    """As the API's docs ask of clients without the SDK: `x-should-retry` decides, else the status."""
    should = response.headers.get("x-should-retry")
    status = response.status_code
    if should == "false" or (should != "true" and status not in (408, 409, 429) and status < 500):
        return None
    try:
        wait = max(0.0, float(response.headers.get("retry-after", RETRY_WAIT)))
    except ValueError:
        wait = RETRY_WAIT
    return wait if wait <= MAX_WAIT else None  # the runner is waiting too


def _read(response: httpx.Response) -> Answer:
    try:
        message = response.json()
        u = message["usage"]
        usage = Usage(u["input_tokens"], u.get("cache_creation_input_tokens") or 0,
                      u.get("cache_read_input_tokens") or 0, u["output_tokens"])
        stop_reason = message["stop_reason"]
        # Thinking blocks may come first.
        text = "".join(b["text"] for b in message["content"] if b["type"] == "text").strip()
    except (ValueError, KeyError, TypeError):
        return Answer("bad_response")
    if stop_reason != "end_turn":
        return Answer(stop_reason or "unfinished", usage=usage)
    return Answer(OK, text, usage) if text else Answer("empty", usage=usage)


class Scripted:
    """COACH_PROVIDER=scripted, on the laptop only: fixed answers without a key, to try the app against
    `scripts/serve.py`. Reads "knee" as an injury."""

    def warm_up(self) -> None:
        pass

    def ask(self, purpose: Purpose, facts: str, messages: list[Message]) -> Answer:
        time.sleep(float(os.environ.get("COACH_SCRIPTED_SECONDS", "1")))
        said = messages[-1].text
        usage = Usage(input=len(facts) // 4, output=60)
        if purpose.schema:
            if "knee" not in said.lower():
                return Answer(OK, '{"new_notes": [], "resolve_ids": [], "mentioned_ids": []}', usage)
            return Answer(OK, '{"new_notes": [{"text": "Knee sore after the run", "kind": "injury"}], '
                              '"resolve_ids": [], "mentioned_ids": []}', usage)
        following = next((line for line in facts.splitlines() if line.startswith("Next session")),
                         "Next session: see the card.")
        return Answer(OK, f"[scripted by the server] I read: “{said[:80]}”. {following[:160]}", usage)


_provider: Provider | None = None


def provider_from_env() -> Provider | None:
    """Kept between warm invocations (one connection). None: no key, so no coach."""
    global _provider
    if _provider is None:
        # RUNSTEADY_ENV: only on Scaleway.
        if (os.environ.get("COACH_PROVIDER") == "scripted"
                and not os.environ.get("RUNSTEADY_ENV")):
            _provider = Scripted()
        elif key := os.environ.get("ANTHROPIC_API_KEY"):
            _provider = Claude(key)
    return _provider
