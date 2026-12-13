"""Device tokens the phones registered (K2 spike).

Spike only: one table, no install ids, so a run push goes to every registered
phone (dev namespace, one tester). K3a replaces this with installs + runs.
Deployed: Serverless SQL (DATABASE_URL, role readwrite; the table comes from
schema.sql, run by deploy/deploy with the deploy key). Local and tests: memory.
"""

import os
import ssl
from dataclasses import dataclass
from typing import Protocol
from urllib.parse import parse_qs, unquote, urlparse


@dataclass(frozen=True)
class Device:
    token: str
    environment: str


class DeviceStore(Protocol):
    def save(self, device: Device) -> None: ...
    def all(self) -> list[Device]: ...
    def forget(self, token: str) -> None: ...


class MemoryStore:
    def __init__(self) -> None:
        self._devices: dict[str, Device] = {}

    def save(self, device: Device) -> None:
        self._devices[device.token] = device

    def all(self) -> list[Device]:
        return list(self._devices.values())

    def forget(self, token: str) -> None:
        self._devices.pop(token, None)


def connect(url: str):
    """A pg8000 connection from postgres://user:password@host:port/db. TLS (verified) unless the
    URL says sslmode=disable (a local test database)."""
    import pg8000.native  # only where a database is configured

    parts = urlparse(url)
    plain = parse_qs(parts.query).get("sslmode") == ["disable"]
    return pg8000.native.Connection(
        user=unquote(parts.username or ""),
        password=unquote(parts.password or ""),
        host=parts.hostname,
        port=parts.port or 5432,
        database=parts.path.lstrip("/") or None,
        ssl_context=None if plain else ssl.create_default_context(),
        timeout=20,  # Serverless SQL wakes from zero CPU first
    )


class PostgresStore:
    def __init__(self, url: str) -> None:
        self._url = url

    def _run(self, sql: str, **params):
        conn = connect(self._url)
        try:
            return conn.run(sql, **params)
        finally:
            conn.close()

    def save(self, device: Device) -> None:
        self._run(
            "INSERT INTO spike_devices (device_token, environment) VALUES (:t, :e) "
            "ON CONFLICT (device_token) DO UPDATE SET environment = :e, updated_at = now()",
            t=device.token, e=device.environment,
        )

    def all(self) -> list[Device]:
        rows = self._run("SELECT device_token, environment FROM spike_devices")
        return [Device(token, env) for token, env in rows]

    def forget(self, token: str) -> None:
        self._run("DELETE FROM spike_devices WHERE device_token = :t", t=token)


_memory = MemoryStore()


def store_from_env() -> DeviceStore:
    url = os.environ.get("DATABASE_URL", "")
    return PostgresStore(url) if url else _memory
