"""Encrypts every stored report with a public key: the server can write reports, not read them. The
private key is only on the laptop (keys.py), so a hacked server gives away what arrives during the
hack, not the archive.

HPKE (RFC 9180), hybrid ML-KEM-768 + X25519, HKDF-SHA256, AES-256-GCM.
Object: b"RSR2" + key id (8 bytes) + HPKE output. The header and the object's name are authenticated
along with it, so a stored report can't be passed off as another reporter's. Not who wrote it:
anyone with the public key and write access to the bucket can add a report.
Until DR12 (2026-12) objects were b"RSR1", with a key the server had too; keys.py still reads them.

public_key.txt is made by `scripts/reports new-key` and committed: it's no secret, and dev and prod
share it (one bucket).

`cryptography` is the only compiled dependency, so it's imported when a report needs it: if it can't load
in the runtime, /reports answers 500 (the phone retries) and the coach keeps working. Pushes need it too
(push_relay/apns.py); /health answers 503.
"""

import base64
import binascii
import hashlib
from pathlib import Path
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from cryptography.hazmat.primitives.hpke import Suite

MAGIC = b"RSR2"
KEY_ID = 8
HEADER = len(MAGIC) + KEY_ID
PUBLIC_KEY_FILE = Path(__file__).with_name("public_key.txt")

_MLKEM = 1184  # the public key is the ML-KEM half, then the X25519 half
_X25519 = 32


class CryptoError(Exception):
    pass


def key_id(public: bytes) -> bytes:
    """Which private key opens a report: the start of the public key's SHA-256."""
    return hashlib.sha256(public).digest()[:KEY_ID]


def public_key() -> bytes | None:
    """None when there's no file; a malformed key raises, rather than storing something unreadable."""
    if not PUBLIC_KEY_FILE.exists():
        return None
    lines = PUBLIC_KEY_FILE.read_text().splitlines()
    text = "".join(line.strip() for line in lines if not line.startswith("#"))
    try:
        raw = base64.b64decode(text, validate=True)
    except binascii.Error as e:
        raise CryptoError("the public key is not base64") from e
    if len(raw) != _MLKEM + _X25519:
        raise CryptoError(f"the public key must be {_MLKEM + _X25519} bytes")
    return raw


def suite() -> "Suite":
    from cryptography.hazmat.primitives.hpke import AEAD, KDF, KEM, Suite

    return Suite(KEM.MLKEM768_X25519, KDF.HKDF_SHA256, AEAD.AES_256_GCM)


def context(header: bytes, name: str) -> bytes:
    """What HPKE authenticates besides the content (`info`)."""
    return header + name.encode()


def encrypt(public: bytes, name: str, data: bytes) -> bytes:
    from cryptography.hazmat.primitives.asymmetric.mlkem import MLKEM768PublicKey
    from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PublicKey
    from cryptography.hazmat.primitives.hpke import MLKEM768X25519PublicKey

    header = MAGIC + key_id(public)
    try:
        key = MLKEM768X25519PublicKey(MLKEM768PublicKey.from_public_bytes(public[:_MLKEM]),
                                      X25519PublicKey.from_public_bytes(public[_MLKEM:]))
    except ValueError as e:
        raise CryptoError("the public key is malformed") from e
    return header + suite().encrypt(data, key, info=context(header, name))


def check_encryption() -> None:
    """For /health: raises when no report could be encrypted. Fine without a key: /reports says 503."""
    if public := public_key():
        encrypt(public, "health", b"")
