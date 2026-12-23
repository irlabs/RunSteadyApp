"""`scripts/reports`, on the laptop: the only place with the private key (keys.py).

    scripts/reports pull                  # bucket runsteady-reports, S3 key from deploy/dev.env
    scripts/reports pull --env prod
    scripts/reports pull --env local      # REPORTS_DIR from server/.env
    scripts/reports new-key               # once: the key pair (--replace: a new one, keeps the old)
    scripts/reports reencrypt             # DR12, once: RSR1 objects → RSR2

`pull` downloads, decrypts and unpacks what's new into the gitignored `reports/` folder at the repo
root, one folder per reporter. It never writes to the bucket. Files no longer on the server (the
runner opted out, or 180 days passed) are listed; `--prune` deletes them here too.
"""

import argparse
import gzip
import json
import os
import sys
from pathlib import Path

from . import crypto, keys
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


def pull(bucket: Bucket, keyring: keys.Keyring, out: Path, *,
         prune: bool = False) -> dict[str, list[str]]:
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
            content = json.loads(gzip.decompress(keyring.decrypt(name, bucket.get(name))))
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


def reencrypt(bucket: Bucket, keyring: keys.Keyring, public: bytes) -> dict[str, list[str]]:
    """Rewrites every RSR1 object with the public key, once the deployed server no longer makes them.
    Nothing is written that the private key here can't read back. Don't run it while a runner may be
    opting out or sending that same report: the rewrite would win."""
    result: dict[str, list[str]] = {"changed": [], "failed": []}
    for name, _ in list(bucket.objects(PREFIX)):
        blob = bucket.get(name)
        if not blob.startswith(keys.OLD_MAGIC):
            continue
        try:
            content = keyring.decrypt(name, blob)
            changed = crypto.encrypt(public, name, content)
            if keyring.decrypt(name, changed) != content:
                raise crypto.CryptoError(f"{name}: reads back differently")
        except crypto.CryptoError as e:
            result["failed"].append(str(e))
            continue
        bucket.put(name, changed)
        result["changed"].append(name)
    return result


def new_key(*, replace: bool) -> int:
    try:
        path = keys.create(replace=replace)
    except FileExistsError as e:
        print(f"{e}: there is a key already. --replace makes a new one.", file=sys.stderr)
        return 1
    print(f"private  {path}\n"
          "         Copy it to the password manager now: without it the reports can't be read.\n"
          f"public   {crypto.PUBLIC_KEY_FILE}\n"
          "         Commit it, then deploy.")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(prog="scripts/reports")
    parser.add_argument("command", choices=["pull", "new-key", "reencrypt"])
    parser.add_argument("--env", default="dev", choices=["dev", "prod", "local"])
    parser.add_argument("--out", type=Path, default=SERVER.parent / "reports")
    parser.add_argument("--prune", action="store_true", help="delete local files gone on the server")
    parser.add_argument("--replace", action="store_true", help="new-key: although there is one")
    args = parser.parse_args()
    if args.command == "new-key":
        return new_key(replace=args.replace)
    if args.env == "local":
        load_env(SERVER / ".env")
        os.environ.pop("REPORTS_BUCKET", None)
    else:
        load_env(SERVER / "deploy" / f"{args.env}.env")
        # The functions' own S3 key (runsteady-db), as deploy/deploy hands it to them.
        os.environ.setdefault("REPORTS_BUCKET", "runsteady-reports")
        os.environ.setdefault("S3_ACCESS_KEY", os.environ.get("DB_APP_ACCESS_KEY", ""))
        os.environ.setdefault("S3_SECRET_KEY", os.environ.get("DB_APP_SECRET", ""))
    bucket, private = bucket_from_env(), keys.load()
    if bucket is None or not private:
        print(f"No bucket, or no reports-*.key in {keys.FOLDER}: see deploy/README.md",
              file=sys.stderr)
        return 1
    # REPORTS_KEY: only until no RSR1 objects are left.
    keyring = keys.Keyring(private, keys.old_key(os.environ.get("REPORTS_KEY", "")))
    if args.command == "reencrypt":
        if (public := crypto.public_key()) is None:
            print(f"No {crypto.PUBLIC_KEY_FILE}", file=sys.stderr)
            return 1
        result = reencrypt(bucket, keyring, public)
        for name in result["changed"]:
            print("changed", name.removeprefix(PREFIX))
        for line in result["failed"]:
            print("FAILED", line, file=sys.stderr)
        print(f"{len(result['changed'])} changed, {len(result['failed'])} failed")
        return 1 if result["failed"] else 0
    result = pull(bucket, keyring, args.out, prune=args.prune)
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
