# Cryptography in Run Steady

The single list of cryptographic techniques we use: what, where, with which parameters, and whether each is still safe. Any change to cryptography in the code changes this file in the same commit.

Last full review: **2026-12-23** (code at `c26211b`, live TLS checks the same day).

## Verdict

- **No broken algorithm** protects anything. Every technique has at least 128-bit classical strength, except the RSA-2048 certificates of our two hosts (112-bit, still accepted).
- **No known weak implementation** (section 7, step 2).
- **One transport gap:** the API also answers over plain HTTP (S2). The apps only use HTTPS.
- **Quantum:** no stored data depends on a quantum-vulnerable algorithm. Signatures (ES256) and part of the TLS connections do.

## 1. Techniques in our own code

| # | Technique | Parameters | Used for | Code | Library | Strength (classical) | Quantum | Status |
|---|---|---|---|---|---|---|---|---|
| C1 | **HPKE** (RFC 9180, public-key encryption) | Hybrid ML-KEM-768 + X25519, HKDF-SHA256, AES-256-GCM. Header and object name authenticated (`info`) | Diagnostics reports and feedback, before storage. Server: public key only | `server/src/runsteady_server/reports/crypto.py`, private side `reports/keys.py` (laptop) | `cryptography` 51.0.1 | 128-bit (X25519) | OK (ML-KEM-768) | Safe |
| C2 | **SHA-256** as a one-way hash | Input: 256-bit random secret, no salt | Install secret and coach secret in the database | `server/src/runsteady_server/auth.py` `secret_hash` | Python `hashlib` | 256-bit (preimage) | OK | Safe |
| C3 | **ECDSA P-256 + SHA-256** (ES256, signed JWT) | Deterministic nonce (RFC 6979), raw r‖s signature | Proving to Apple that a push is ours | `server/src/runsteady_server/push_relay/apns.py` `provider_token` | `cryptography` 51.0.1 | 128-bit | **Vulnerable** | Safe |
| C4 | **HMAC-SHA-256** (AWS Signature V4) | Key derived in 4 HMAC steps: day, region, service, `aws4_request` | Signing Object Storage requests | `server/src/runsteady_server/s3.py` `sign` | Python `hmac` | Up to 256-bit, limited by Scaleway's secret key | OK | Safe |
| C5 | **SHA-256** as a checksum | – | Request body and canonical request inside C4 | `s3.py` | Python `hashlib` | 128-bit (collision) | OK | Safe |
| C6 | **Secure random** (CSPRNG) | 32 bytes, iOS `SecRandomCopyBytes` | Install secret, coach secret | `Shared/Relay.swift` `RandomSecret.generate` | Apple Security | 256-bit | OK | Safe |
| C7 | **Secure random** (CSPRNG) | Inside HPKE and key generation | A fresh key per report, and the key pair, for C1 | `cryptography` | OpenSSL | See C1 | OK | Safe |
| C8 | **Constant-time compare** | `hmac.compare_digest` on the two hashes | Checking the install secret and the coach secret | `auth.py` `_verified` | Python `hmac` | – | – | Safe |
| C9 | **Random UUID (v4)** as an unguessable id | 122 random bits | Reporter id: whoever knows it can overwrite or delete that reporter's reports | `RunSteady/Reports.swift` `turnOn` | Apple Foundation | 122-bit | OK | Safe |

### Why each is right, and when it stops being right

**C1, report encryption** (since DR12, 2026-12-23). Stored object: `"RSR2"` + key id (8 bytes) + HPKE output.
- The server can encrypt, not decrypt. The private key is only on the laptop and in the password manager.
- Hybrid: safe as long as either ML-KEM-768 or X25519 holds. X25519 alone would leave stored reports quantum-vulnerable.
- HPKE makes a fresh AES key for every report, so there is no nonce limit to watch.
- The object's name is authenticated, so a report can't be moved to another reporter unnoticed. Putting back an *older* version of the same object is not detected.
- It doesn't prove who wrote a report: the public key is no secret, so anyone who can write to the bucket can add or replace one. With `RSR1` they needed `REPORTS_KEY` too. Treat pulled reports as untrusted input.
- The key id is the start of the public key's SHA-256. It finds the private key, see rotation in section 4.
- **`RSR1`** (before DR12): AES-256-GCM with a key (`REPORTS_KEY`) the server had too. None are left since 2026-12-23, and the key is gone from the functions and env files. `scripts/reports` can still read the format, given the key.

**C2, secret hash.** No salt and no slow hash (bcrypt, Argon2) is correct **only** because the secret is 256 random bits, which can't be guessed. If a user-chosen password ever comes in, this must become Argon2id.

**C3, APNs token.** Apple prescribes ES256. A token is reused for 40 minutes and sent only to Apple. `cryptography` is compiled: if it can't load on the server, pushes and reports fail, the other routes keep working, and `/health` answers 503 (also when it can't encrypt a report), which makes `deploy/deploy` fail. Until 2026-12-23 the `ecdsa` library signed the tokens. It leaks timing (CVE-2024-23342, "Minerva"): measuring many signatures can reveal the private key, and no fix is planned [6][7]. Don't bring it back.

**C4, storage signing.** Scaleway prescribes it (S3-compatible). Written by hand; a test compares it with a value from AWS's own `botocore`.

**C9, reporter id.** It works as a second secret on top of the install credentials. It is stored in `UserDefaults`, not the Keychain, and is readable in the bucket's object names. Logs only hold a shortened form.

## 2. Cryptography we rely on but don't write

### Connections (TLS)

Measured 2026-12-23 with OpenSSL 4.1.0, which offers post-quantum key exchange. "Hybrid" is X25519MLKEM768: safe as long as either half holds. The result for a real phone depends on its iOS version.

| Connection | Result | Certificate check |
|---|---|---|
| Phone, watch → `api.runsteady.irlabs.nl` | TLS 1.3, hybrid, AES-256-GCM. TLS 1.2 also accepted (ECDHE), 1.0 and 1.1 refused. Certificate: RSA-2048, Let's Encrypt | iOS/watchOS default, no pinning |
| Browser → `runsteady.irlabs.nl` | Same | Browser |
| Server → `api.anthropic.com` (coach) | Not measured from the server | `anthropic` SDK default: certificate and hostname |
| Server → `api.push.apple.com` | TLS 1.3, hybrid, AES-256-GCM | `httpx` default: certificate and hostname, TLS 1.2 or newer |
| Server → Scaleway Object Storage | TLS 1.3, X25519 (**not** post-quantum), AES-256-GCM | `httpx` default, as above |
| Server → database (Postgres) | Not measured | `store.py` `connect`: certificate and hostname, TLS 1.2 or newer. Off only with `sslmode=disable` (local tests) |

iOS and watchOS 26 offer the hybrid key exchange by default [2]. We support iOS 18 and watchOS 10, so older systems connect with a classical exchange (ECDHE).

### Apple platform

| What | Technique | We rely on it for |
|---|---|---|
| Keychain | AES-256-GCM, keys guarded by the Secure Enclave [3] | Install id and secret on phone and watch, coach id and secret on the phone. Class `AfterFirstUnlockThisDeviceOnly`: readable after the first unlock, doesn't move to another device |
| Data Protection | File encryption; default class "until first user authentication" [4] | Runs, check-ins, chat, notes and reports (SwiftData). We set no stricter class |
| iPhone ↔ Watch | AES-256-GCM, or ChaCha20-Poly1305 on older devices. Post-quantum key exchange from iOS/watchOS 26 [5] | The install secret and plan going to the watch (WatchConnectivity). We add no encryption of our own |

### Operations

- **Deploy:** `scw` over HTTPS; website over SSH (algorithms negotiated, not pinned by us).
- **Function secrets:** Scaleway's secret environment variables. Scaleway encrypts them; the algorithm is not verified.
- **Database at rest:** Scaleway's responsibility, not verified. It holds ids, hashes, push tokens, times and app versions; no health data.
- **Laptop:** `reports/` holds **decrypted** reports. FileVault (on, checked 2026-12-23) is their only encryption.

## 3. Looks like cryptography, but protects nothing

Fine as they are. Never build security on them.

| What | Where | Why it's there |
|---|---|---|
| MD5 | `s3.py` `put_expiration` | `Content-MD5` header; C4 does the protecting |
| MD5 | `reports/bucket.py` `FolderBucket` | Local stand-in for an S3 ETag |
| MD5 | `Config/generate_project.py` | Stable ids in the Xcode project |
| Base64, gzip | Reports, secrets in env files | Encoding and compression, not encryption |
| `hashValue` | `Shared/Diagnostics.swift` | Ids for list rows |
| Other UUIDs | Runs, notes, messages, install id | Identifiers. The install id is no secret: C6 is |

## 4. Keys and secrets

| Secret | Kind | Lives in | If it leaks | Replace by |
|---|---|---|---|---|
| Install secret | 256 random bits, per install | Keychain (phone, watch); hash in the database | Someone can act as that one install | By hand: overwrite `secret_hash` in the install's row. The phone gets a 401 at its next `/register` (at most weekly) and makes new credentials. **Don't delete the row:** `/register` would accept the leaked secret again. Read from the code, not tried |
| Coach secret | 256 random bits, per phone | Keychain (phone); hash in the database | Someone can chat at our cost as that one phone, within its daily limit. The server keeps no chats, so there is nothing to read | `scripts/coach-allow remove <id>` stops it. The app never makes a new id by itself: that takes erasing the phone, or a build that clears it |
| Reports private key `reports-<key id>.key` | ML-KEM-768 seed + X25519 key | `~/.config/runsteady/` (mode 600), password manager. Never on the server or in the repo | Reports readable for whoever *also* reaches the bucket. **Lost: the reports are gone** | See below |
| APNs key (`.p8`) | P-256 private key | `~/.config/runsteady/`, function secret, password manager | Pushes in our name, for whoever also has device tokens | Revoke in Apple's developer portal, make a new one, deploy |
| `runsteady-db` API key | Scaleway secret | Function secrets, `server/deploy/*.env` | Database and buckets open; reports stay encrypted, but can be deleted or replaced | New key in Scaleway IAM, deploy |
| `runsteady-deploy` API key | Scaleway secret | `~/.config/scw/`, password manager | Control of the whole backend, including the function secrets | New key in Scaleway IAM |
| Cockpit token `runsteady-cockpit-read` | Scaleway token, query logs and metrics only | Laptop Keychain | The last 7 days of logs (shortened ids, times) and 31 days of metrics readable; nothing can be changed | Delete it in Cockpit → Tokens, make a new one |
| Anthropic API key, proxy (PX) | API key of a workspace for the proxy only | Function secret, `server/deploy/*.env`, `server/.env` | Costs, up to the workspace's monthly spend limit | Revoke in the Claude Console, make a new one, deploy |
| Anthropic API key, old | API key | Not in the app any more since v0.8.11, but **inside every older build that had it** (`Secrets.plist`) | Extractable from those builds; costs | Revoke in the Claude Console once the proxy runs |

All secret files are gitignored, and git history has no `Secrets.plist`, `.p8` or `.env`.

**Changing the reports key:** `scripts/reports new-key --replace`, copy the new private key to the password manager, commit `public_key.txt`, deploy. Keep the old key file: `pull` picks the key by its id. After 180 days every report made with the old key has expired and it can go.

## 5. What the encryption does not protect against

- **A compromised server function, while it lasts.** It sees each report before encrypting it, so whoever controls it reads what arrives. It can't read what was stored before (`RSR2`), but its bucket credentials can delete or replace reports. This is not end-to-end encryption.
- **The laptop.** It holds the private key and the pulled reports.
- **Us.** We can read reports, by design: that is their purpose.
- **Fake apps.** Any client can register an install or a coach id (the coach then still refuses: its id must be on the allowlist). App Attest (LAUNCH A1) is meant to fix that.
- **Metadata.** Object names show the reporter id, the day and the session id in clear.

## 6. Open points

S1 (`ecdsa` leaks timing) was closed on 2026-12-23: see C3 in section 1. S3 (no rotation path for the reports key, and the server could read the archive) the same day: see C1, and section 4 for changing the key.

| # | Point | Risk now | Fix |
|---|---|---|---|
| S2 | **API answers over plain HTTP** (`http://…/health` gives 200) and sends no HSTS header | Low: the apps use `https://`, and iOS blocks plain HTTP by default. A mistyped script would send its secret readable | `http-option=redirected` in `deploy/deploy` (the `scw` CLI has the option; effect not tested) |
| S4 | **Quantum:** ES256, RSA certificates and classical TLS key exchange. NIST deprecates these after 2030 and disallows them after 2035, at every key size [8] | None today | Not ours to choose: Apple (APNs), Let's Encrypt and Scaleway must move first. Check yearly. AES-256, SHA-256 and HMAC can stay |

## 7. Reviewing this file

**When:** once a year, on any new dependency or feature that touches secrets, login, payments or encryption, and when an advisory names something listed here.

Coming up: StoreKit signature checks (LAUNCH A2) and App Attest (A1) add rows.

1. Find uses that aren't listed yet:
   ```bash
   git grep -nIiE 'cryptokit|commoncrypto|SecRandom|SecItem|SecKey|hashlib|hmac|ecdsa|cryptography|hpke|mlkem|urandom|import (secrets|ssl|random)|md5|sha1|sha256|aes|jwt|DCAppAttest' -- '*.swift' '*.py' '*.toml'
   ```
2. Known vulnerabilities in the server's dependencies (run in `server/`):
   ```bash
   uv export --no-dev --no-hashes --no-emit-project | uvx pip-audit --no-deps --disable-pip -r /dev/stdin
   ```
   On 2026-12-23, after PX (`anthropic` and what it needs): no known vulnerabilities.
3. TLS of our API (needs OpenSSL 3.5 or newer to offer the hybrid exchange):
   ```bash
   echo | /opt/homebrew/bin/openssl s_client -connect api.runsteady.irlabs.nl:443 -servername api.runsteady.irlabs.nl 2>/dev/null | grep -E 'Cipher is|group|Temp Key'
   ```
4. The crypto tests (run in `server/`):
   ```bash
   uv run pytest tests/test_auth.py tests/test_apns.py tests/test_s3.py tests/test_reports.py
   ```
5. Update the tables, versions and review date.

## Sources

Read 2026-12-23, except [2] (search excerpt only).

1. [NIST SP 800-38D](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-38d.pdf), section 8.3
2. [Apple: quantum-secure encryption in TLS](https://support.apple.com/en-us/122756)
3. [Apple: Keychain data protection](https://support.apple.com/guide/security/keychain-data-protection-secb0694df1a/web)
4. [Apple: Data Protection classes](https://support.apple.com/guide/security/data-protection-classes-secb010e978a/web)
5. [Apple: System security for watchOS](https://support.apple.com/guide/security/system-security-for-watchos-secc7d85209d/web)
6. [GHSA-wj6h-64fc-37mp / CVE-2024-23342](https://github.com/advisories/GHSA-wj6h-64fc-37mp)
7. [python-ecdsa, Security section](https://github.com/tlsfuzzer/python-ecdsa)
8. [NIST IR 8547, Transition to Post-Quantum Cryptography Standards](https://doi.org/10.6028/NIST.IR.8547) (final, October 2026), tables and section 4.1.3
