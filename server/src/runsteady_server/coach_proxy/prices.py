"""What the model costs (PX3), in US dollars per million tokens. From
https://platform.claude.com/docs/en/about-claude/pricing, read 2026-12-23. A model in prompts.py
without a price here fails the tests.

Only our own estimate for the limits and the dashboard; the Claude Console's cost page is the bill.
"""

from dataclasses import dataclass
from decimal import Decimal


@dataclass(frozen=True)
class Usage:
    """Tokens of one call. `input` is what was neither read from nor written to the cache."""
    input: int = 0
    cache_write: int = 0
    cache_read: int = 0
    output: int = 0

    @property
    def prompt(self) -> int:
        return self.input + self.cache_write + self.cache_read


@dataclass(frozen=True)
class Rate:
    input: Decimal
    cache_write: Decimal  # kept 5 minutes
    cache_read: Decimal
    output: Decimal

    def cost(self, usage: Usage) -> Decimal:
        return (self.input * usage.input + self.cache_write * usage.cache_write
                + self.cache_read * usage.cache_read + self.output * usage.output) / 1_000_000


def _rate(*dollars: str) -> Rate:
    return Rate(*map(Decimal, dollars))


@dataclass(frozen=True)
class Price:
    rate: Rate
    long_over: int | None = None  # a prompt of more tokens than this pays `long` for all of them
    long: Rate | None = None

    def cost(self, usage: Usage) -> Decimal:
        is_long = self.long_over is not None and usage.prompt > self.long_over
        return (self.long if is_long else self.rate).cost(usage)


PRICES: dict[str, Price] = {
    "claude-haiku-5-5": Price(_rate("0.10", "0.125", "0.01", "0.50"), long_over=100_000,
                              long=_rate("0.50", "0.625", "0.05", "2.50")),
    "claude-sonnet-5-6": Price(_rate("2", "2.50", "0.10", "10")),
    "claude-opus-5-6": Price(_rate("4", "5", "0.20", "20")),
}


def cost(model: str, usage: Usage) -> Decimal:
    return PRICES[model].cost(usage)
