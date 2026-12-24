"""The model behind the coach (PX5). One small interface, so an EU model (C3) can take its place.

`anthropic` is imported on first use only: it takes seconds on a small function, and the push routes
share this code. `/coach/status` warms it up while the runner taps through the questions.
"""

import os
import time
from dataclasses import dataclass, field
from typing import Protocol

from .prices import Usage
from .prompts import Purpose

OK = "ok"
API = "https://api.anthropic.com"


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
    def __init__(self, api_key: str, http_client=None) -> None:
        self._api_key = api_key
        self._http_client = http_client  # tests
        self._client = None

    def warm_up(self) -> None:
        if self._client is None:
            import anthropic

            # The address is fixed: an ANTHROPIC_BASE_URL left in some environment would get the key.
            self._client = anthropic.Anthropic(api_key=self._api_key, base_url=API,
                                               http_client=self._http_client)

    def ask(self, purpose: Purpose, facts: str, messages: list[Message]) -> Answer:
        self.warm_up()
        import anthropic

        output: dict = {"effort": purpose.effort}
        if purpose.schema:
            output["format"] = {"type": "json_schema", "schema": purpose.schema}
        client = self._client.with_options(timeout=purpose.timeout, max_retries=purpose.retries)
        try:
            response = client.messages.create(
                model=purpose.model,
                max_tokens=purpose.max_tokens,
                system=[
                    # The same for everyone, so cached (once it's long enough for the model to cache).
                    {"type": "text", "text": purpose.instructions,
                     "cache_control": {"type": "ephemeral"}},
                    {"type": "text", "text": facts},
                ],
                messages=[{"role": "user" if m.from_runner else "assistant", "content": m.text}
                          for m in messages],
                output_config=output,
            )
        except anthropic.APITimeoutError:
            return Answer("timeout")
        except anthropic.APIStatusError as e:
            return Answer(f"http_{e.status_code}")
        except anthropic.APIConnectionError:
            return Answer("no_connection")
        u = response.usage
        usage = Usage(u.input_tokens, u.cache_creation_input_tokens or 0,
                      u.cache_read_input_tokens or 0, u.output_tokens)
        if response.stop_reason != "end_turn":
            return Answer(response.stop_reason or "unfinished", usage=usage)
        # Thinking blocks may come first.
        text = "".join(b.text for b in response.content if b.type == "text").strip()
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
