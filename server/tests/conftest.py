import json
import secrets
import sys
import uuid
from typing import Any

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec


def make_event(method: str, path: str, body: Any = None, headers: dict | None = None) -> dict:
    return {
        "httpMethod": method,
        "path": path,
        "headers": headers or {},
        "queryStringParameters": {},
        "body": "" if body is None else json.dumps(body),
    }


class App:
    """An app install's credentials, as the phone makes them (and the watch gets them)."""

    def __init__(self) -> None:
        self.install_id = str(uuid.uuid4()).upper()  # Swift's uuidString
        self.secret = secrets.token_urlsafe(32)

    @property
    def headers(self) -> dict:
        return {"X-Install-Id": self.install_id, "Authorization": f"Bearer {self.secret}"}

    @property
    def id(self) -> str:
        return self.install_id.lower()


@pytest.fixture
def app() -> App:
    return App()


class Coach:
    """A phone's coach id and secret (PX1): nothing to do with its install."""

    def __init__(self) -> None:
        self.coach_id = str(uuid.uuid4()).upper()
        self.secret = secrets.token_urlsafe(32)

    @property
    def headers(self) -> dict:
        return {"X-Coach-Id": self.coach_id, "Authorization": f"Bearer {self.secret}"}

    @property
    def id(self) -> str:
        return self.coach_id.lower()


@pytest.fixture
def coach() -> Coach:
    return Coach()


@pytest.fixture
def apns_key() -> ec.EllipticCurvePrivateKey:
    return ec.generate_private_key(ec.SECP256R1())


@pytest.fixture
def apns_key_pem(apns_key) -> str:
    """As in Apple's .p8 file."""
    return apns_key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                  serialization.NoEncryption()).decode()


def break_cryptography(monkeypatch) -> None:
    """`cryptography` can't load, as in a runtime it wasn't built for. Every submodule too: Python
    finds those that are loaded already without looking at the package."""
    names = [n for n in sys.modules if n.split(".")[0] == "cryptography"]
    for name in {"cryptography", *names}:
        monkeypatch.setitem(sys.modules, name, None)


@pytest.fixture(autouse=True)
def store(monkeypatch):
    """A fresh memory store behind every route (no DATABASE_URL in tests)."""
    from runsteady_server import store as store_module

    monkeypatch.delenv("DATABASE_URL", raising=False)
    monkeypatch.delenv("DUE_BUCKET", raising=False)  # no due markers unless a test adds them
    fresh = store_module.MemoryStore()
    monkeypatch.setattr(store_module, "_memory", fresh)
    return fresh


def call(path: str, body: Any = None, headers: dict | None = None,
         method: str = "POST") -> tuple[int, dict]:
    from runsteady_server.api import handle

    response = handle(make_event(method, path, body, headers), {})
    return response["statusCode"], json.loads(response["body"])
