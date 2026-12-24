"""Prompts, models and prices in the repo (PX3, PX5)."""

from decimal import Decimal
from hashlib import sha256

from runsteady_server.coach_proxy.prices import PRICES, Usage, cost
from runsteady_server.coach_proxy.prompts import PURPOSES, VERSION


def test_every_change_to_the_prompts_is_a_new_version():
    """Changed instructions, a model, an effort or the schema? Raise VERSION in prompts.py and put the
    new pair here."""
    fingerprint = sha256(repr(sorted(PURPOSES.items())).encode()).hexdigest()[:12]
    assert (VERSION, fingerprint) == (3, "d87388312db8")


def test_every_model_has_a_price():
    assert {p.model for p in PURPOSES.values()} <= PRICES.keys()


def test_every_call_fits_the_functions_90_seconds():
    """With room for a cold start: the instance, then the database."""
    assert all(p.timeout * (p.retries + 1) <= 62 for p in PURPOSES.values())


def test_wrap_up_and_reply_share_their_cache():
    assert PURPOSES["wrap-up"].instructions == PURPOSES["reply"].instructions


def test_haiku_costs():
    million = 1_000_000
    small = Usage(input=10_000, cache_write=10_000, cache_read=10_000, output=10_000)
    assert cost("claude-haiku-5-5", small) == Decimal("0.00735")
    # The cache counts for the prompt's length; the output doesn't.
    at_the_line = Usage(input=50_000, cache_read=50_000, output=million)
    assert cost("claude-haiku-5-5", at_the_line) == Decimal("0.5055")
    over = Usage(input=50_001, cache_read=50_000, output=million)
    assert cost("claude-haiku-5-5", over) == Decimal("2.5275005")
