"""The private side of report encryption. Laptop only: the server never has a private key.

One file per key, `~/.config/runsteady/reports-<key id>.key` (outside the repo, so no deploy can
upload it), plus a copy in the password manager. Lose it and the reports are gone. A changed key is
an extra file: old reports keep opening with the old one, until they've expired (180 days).

File: base64 of the ML-KEM-768 seed (64 bytes) + the X25519 key (32 bytes).
"""

import base64
import binascii
import os
from collections.abc import Iterable
from dataclasses import dataclass
from pathlib import Path

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.asymmetric.mlkem import MLKEM768PrivateKey
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.hpke import MLKEM768X25519PrivateKey

from . import crypto
from .crypto import CryptoError

FOLDER = Path("~/.config/runsteady").expanduser()
OLD_MAGIC = b"RSR1"  # + 12-byte nonce + AES-256-GCM, REPORTS_KEY
_SEED, _X25519, _NONCE = 64, 32, 12


@dataclass(frozen=True)
class PrivateKey:
    mlkem: MLKEM768PrivateKey
    x25519: X25519PrivateKey

    @classmethod
    def generate(cls) -> "PrivateKey":
        return cls(MLKEM768PrivateKey.generate(), X25519PrivateKey.generate())

    @classmethod
    def from_text(cls, text: str) -> "PrivateKey":
        raw = _base64(text.strip(), _SEED + _X25519)
        return cls(MLKEM768PrivateKey.from_seed_bytes(raw[:_SEED]),
                   X25519PrivateKey.from_private_bytes(raw[_SEED:]))

    def text(self) -> str:
        raw = self.mlkem.private_bytes_raw() + self.x25519.private_bytes_raw()
        return base64.b64encode(raw).decode() + "\n"

    def public_raw(self) -> bytes:
        return (self.mlkem.public_key().public_bytes_raw()
                + self.x25519.public_key().public_bytes_raw())

    def public_text(self) -> str:
        return (f"# Public key {self.key_id.hex()} for diagnostics reports (`scripts/reports new-key`)."
                f" Not a secret.\n{base64.b64encode(self.public_raw()).decode()}\n")

    @property
    def key_id(self) -> bytes:
        return crypto.key_id(self.public_raw())


class Keyring:
    """Every key we have, and the one the server had until DR12."""

    def __init__(self, private: Iterable[PrivateKey], old_key: bytes | None = None) -> None:
        self._private = {key.key_id: key for key in private}
        self._old_key = old_key

    def decrypt(self, name: str, blob: bytes) -> bytes:
        try:
            if blob.startswith(crypto.MAGIC):
                return self._open(name, blob)
            if blob.startswith(OLD_MAGIC):
                return self._open_old(name, blob)
        except (InvalidTag, ValueError) as e:
            raise CryptoError(f"{name}: wrong key, or the object was changed") from e
        raise CryptoError(f"{name}: not an encrypted report")

    def _open(self, name: str, blob: bytes) -> bytes:
        header, sealed = blob[:crypto.HEADER], blob[crypto.HEADER:]
        wanted = header[len(crypto.MAGIC):]
        key = self._private.get(wanted)
        if key is None:
            raise CryptoError(f"{name}: no private key {wanted.hex()}")
        return crypto.suite().decrypt(sealed, MLKEM768X25519PrivateKey(key.mlkem, key.x25519),
                                      info=crypto.context(header, name))

    def _open_old(self, name: str, blob: bytes) -> bytes:
        if self._old_key is None:
            raise CryptoError(f"{name}: old format, and no REPORTS_KEY")
        nonce, sealed = blob[len(OLD_MAGIC):][:_NONCE], blob[len(OLD_MAGIC) + _NONCE:]
        return AESGCM(self._old_key).decrypt(nonce, sealed, name.encode())


def _base64(text: str, size: int) -> bytes:
    try:
        raw = base64.b64decode(text, validate=True)
    except binascii.Error as e:
        raise CryptoError("not base64") from e
    if len(raw) != size:
        raise CryptoError(f"must be {size} bytes")
    return raw


def old_key(text: str) -> bytes | None:
    """REPORTS_KEY, as long as RSR1 objects exist. None when empty."""
    if not text:
        return None
    try:
        return _base64(text, 32)
    except CryptoError as e:
        raise CryptoError(f"REPORTS_KEY: {e}") from e


def load(folder: Path = FOLDER) -> list[PrivateKey]:
    keys = []
    for path in sorted(folder.glob("reports-*.key")):
        try:
            keys.append(PrivateKey.from_text(path.read_text()))
        except CryptoError as e:
            raise CryptoError(f"{path.name}: {e}") from e
    return keys


def create(folder: Path = FOLDER, public_file: Path | None = None, *, replace: bool = False) -> Path:
    """Makes a key pair and returns the private key's file. The private half is written first: a
    public key without it would make reports nobody can read."""
    public_file = public_file or crypto.PUBLIC_KEY_FILE
    if public_file.exists() and not replace:
        raise FileExistsError(f"{public_file} exists")
    key = PrivateKey.generate()
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    path = folder / f"reports-{key.key_id.hex()}.key"
    with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as file:
        file.write(key.text())
    public_file.write_text(key.public_text())
    return path
