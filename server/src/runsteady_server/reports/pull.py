"""`scripts/reports pull`: downloads, decrypts and unpacks what's new into the gitignored `reports/`
folder at the repo root, one folder per reporter. Never writes to the bucket.

    scripts/reports pull                  # bucket runsteady-reports, keys from deploy/dev.env
    scripts/reports pull --env prod
    scripts/reports pull --env local      # REPORTS_DIR and REPORTS_KEY from server/.env

Files no longer on the server (the runner opted out, or 180 days passed) are listed; `--prune`
deletes them here too.
"""

import argparse
import gzip
import json
import os
import sys
from pathlib import Path

from . import crypto
from .bucket import PREFIX, Bucket, bucket_from_env

SERVER = Path(__file__).resolve().parents[3]
STATE = ".pulled.json"  # key → etag of what was pulled; an overwritten report comes again


def load_env(path: Path) -> None:
    if not path.exists():
        return
    for line in path.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            key, value = line.split("=", 1)
            os.environ.setdefault(key.strip(), value.strip())


def pull(bucket: Bucket, key: bytes, out: Path, *, prune: bool = False) -> dict[str, list[str]]:
    """What happened, by kind: new, gone (no longer on the server), failed."""
    state_file = out / STATE
    state: dict[str, str] = json.loads(state_file.read_text()) if state_file.exists() else {}
    result: dict[str, list[str]] = {"new": [], "gone": [], "failed": []}
    seen = set()
    for name, etag in bucket.objects(PREFIX):
        target = out / name.removeprefix(PREFIX)
        if not target.resolve().is_relative_to(out.resolve()):
            result["failed"].append(f"{name}: outside {out}")
            continue
        seen.add(name)
        if state.get(name) == etag and target.exists():
            continue
        try:
            content = json.loads(gzip.decompress(crypto.decrypt(key, name, bucket.get(name))))
        except (crypto.CryptoError, OSError, EOFError, ValueError) as e:
            result["failed"].append(f"{name}: {e}")
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        # Swift writes keys in random order; sorted, two files can be compared.
        target.write_text(json.dumps(content, indent=2, ensure_ascii=False, sort_keys=True))
        state[name] = etag
        result["new"].append(name)
    for name in sorted(set(state) - seen):
        result["gone"].append(name)
        if prune:
            target = out / name.removeprefix(PREFIX)
            target.unlink(missing_ok=True)
            for folder in (target.parent, target.parent.parent):  # feedback/, the reporter's
                if folder != out and folder.is_dir() and not any(folder.iterdir()):
                    folder.rmdir()
            del state[name]
    out.mkdir(parents=True, exist_ok=True)
    state_file.write_text(json.dumps(state, indent=2, sort_keys=True))
    return result


def main() -> int:
    parser = argparse.ArgumentParser(prog="scripts/reports")
    parser.add_argument("command", choices=["pull"])
    parser.add_argument("--env", default="dev", choices=["dev", "prod", "local"])
    parser.add_argument("--out", type=Path, default=SERVER.parent / "reports")
    parser.add_argument("--prune", action="store_true", help="delete local files gone on the server")
    args = parser.parse_args()
    if args.env == "local":
        load_env(SERVER / ".env")
        os.environ.pop("REPORTS_BUCKET", None)
    else:
        load_env(SERVER / "deploy" / f"{args.env}.env")
        # The functions' own S3 key (runsteady-db), as deploy/deploy hands it to them.
        os.environ.setdefault("REPORTS_BUCKET", "runsteady-reports")
        os.environ.setdefault("S3_ACCESS_KEY", os.environ.get("DB_APP_ACCESS_KEY", ""))
        os.environ.setdefault("S3_SECRET_KEY", os.environ.get("DB_APP_SECRET", ""))
    bucket, key = bucket_from_env(), crypto.key_from_env()
    if bucket is None or key is None:
        print("No REPORTS_KEY, or no bucket: see deploy/README.md", file=sys.stderr)
        return 1
    result = pull(bucket, key, args.out, prune=args.prune)
    for name in result["new"]:
        print("new   ", name.removeprefix(PREFIX))
    for name in result["gone"]:
        print("pruned" if args.prune else "gone  ", name.removeprefix(PREFIX))
    for line in result["failed"]:
        print("FAILED", line, file=sys.stderr)
    print(f"{len(result['new'])} new, {len(result['gone'])} gone, {len(result['failed'])} failed"
          f" → {args.out}")
    return 1 if result["failed"] else 0


if __name__ == "__main__":
    sys.exit(main())
