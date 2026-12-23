"""AES-256-GCM around every stored report, whatever the bucket's own encryption does.

Object: b"RSR1" + 12 random bytes (nonce) + ciphertext with tag. The object's key is authenticated
along with it, so a stored report can't be passed off as another reporter's.
REPORTS_KEY: 32 bytes as base64 (`openssl rand -base64 32`), a function secret, never in the repo.
Lose it and the stored reports are gone.

`cryptography` is the only compiled dependency, so it's imported when a report needs it: if it can't load
in the runtime, /reports answers 500 (the phone retries) and the coach keeps working. Pushes need it too
(push_relay/apns.py); /health answers 503.
"""

import base64
import binascii
import os

MAGIC = b"RSR1"
_NONCE = 12


class CryptoError(Exception):
    pass


def key_from_env() -> bytes | None:
    """None when not set; a malformed key raises, rather than storing something unreadable."""
    raw = os.environ.get("REPORTS_KEY", "")
    if not raw:
        return None
    try:
        key = base64.b64decode(raw, validate=True)
    except binascii.Error as e:
        raise CryptoError("REPORTS_KEY is not base64") from e
    if len(key) != 32:
        raise CryptoError("REPORTS_KEY must be 32 bytes")
    return key


def encrypt(key: bytes, name: str, data: bytes) -> bytes:
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM

    nonce = os.urandom(_NONCE)
    return MAGIC + nonce + AESGCM(key).encrypt(nonce, data, name.encode())


def decrypt(key: bytes, name: str, blob: bytes) -> bytes:
    from cryptography.exceptions import InvalidTag
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM

    if not blob.startswith(MAGIC):
        raise CryptoError(f"{name}: not an encrypted report")
    nonce, sealed = blob[len(MAGIC):][:_NONCE], blob[len(MAGIC) + _NONCE:]
    try:
        return AESGCM(key).decrypt(nonce, sealed, name.encode())
    except (InvalidTag, ValueError) as e:
        raise CryptoError(f"{name}: wrong key, or the object was changed") from e
