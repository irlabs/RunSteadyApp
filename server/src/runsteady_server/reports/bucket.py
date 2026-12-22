"""Where the reports live: bucket `runsteady-reports` (REPORTS_BUCKET, with the S3 keys), or a local
folder (REPORTS_DIR) for `scripts/serve.py`. Encrypted objects either way.

    reports/<reporter id>/<yyyy-mm-dd>-<session id>.json
    reports/<reporter id>/feedback/<session id>-<timestamp>.json
"""

import hashlib
import os
from collections.abc import Iterator
from pathlib import Path
from typing import Protocol

from ..s3 import S3Client, S3Config

PREFIX = "reports/"
RETENTION_DAYS = 180


class Bucket(Protocol):
    def put(self, key: str, body: bytes = b"") -> None: ...
    def get(self, key: str) -> bytes: ...
    def delete(self, key: str) -> None: ...
    def objects(self, prefix: str) -> Iterator[tuple[str, str]]:
        """Every (key, etag) under `prefix`, in key order."""
        ...


class FolderBucket:
    """Local runs. Keys are made by the handler from checked ids and dates, never from raw input."""

    def __init__(self, root: Path) -> None:
        self.root = root

    def put(self, key: str, body: bytes = b"") -> None:
        path = self.root / key
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(body)

    def get(self, key: str) -> bytes:
        return (self.root / key).read_bytes()

    def delete(self, key: str) -> None:
        (self.root / key).unlink(missing_ok=True)

    def objects(self, prefix: str) -> Iterator[tuple[str, str]]:
        found = (p for p in self.root.rglob("*") if p.is_file())
        for key in sorted(p.relative_to(self.root).as_posix() for p in found):
            if key.startswith(prefix):
                yield key, hashlib.md5(self.get(key), usedforsecurity=False).hexdigest()


_client: S3Client | None = None


def bucket_from_env() -> Bucket | None:
    """Kept between warm invocations. None: not configured."""
    global _client
    if name := os.environ.get("REPORTS_BUCKET", ""):
        if _client is None or _client.config.bucket != name:
            _client = S3Client(S3Config(name, os.environ["S3_ACCESS_KEY"],
                                        os.environ["S3_SECRET_KEY"]))
        return _client
    if folder := os.environ.get("REPORTS_DIR", ""):
        return FolderBucket(Path(folder))
    return None
