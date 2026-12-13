import json
from typing import Any

import pytest


def make_event(method: str, path: str, body: Any = None, headers: dict | None = None) -> dict:
    return {
        "httpMethod": method,
        "path": path,
        "headers": headers or {},
        "queryStringParameters": {},
        "body": "" if body is None else json.dumps(body),
    }


@pytest.fixture
def allow_unauthenticated(monkeypatch):
    monkeypatch.setenv("RUNSTEADY_ALLOW_UNAUTHENTICATED", "1")


@pytest.fixture(autouse=True)
def deny_by_default(monkeypatch):
    monkeypatch.delenv("RUNSTEADY_ALLOW_UNAUTHENTICATED", raising=False)
