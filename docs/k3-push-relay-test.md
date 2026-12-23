# K3g: push relay, device test round

Questions: with the full relay (install credentials, `/run-ended`, `/run-received`, CRON reminder), does a real run announce the check-in on the locked phone, without a double notification when the phone has the run itself, and with one reminder (server or local, never both)? Plus the two K2d trials still open. Plan: [TASKS.md](../TASKS.md) Phase K. Relay API: [server/README.md](../server/README.md).

Logs: phone **Push** / **Notify**, watch **Relay** / **WC**, server in Cockpit (`register`, `run-ended … state=new|received or repeated`, `push … status=`, `run-received`, `reminder`, `cron`).

## 0. Once: deploy and install

1. Server (your own terminal, needs `scw`): `cd server && deploy/deploy dev` (dev still holds `api.runsteady.irlabs.nl`; prod (K3f) comes before the TestFlight beta, see [deploy/README.md](../server/deploy/README.md)). The schema step prints `▸ migration 001_installs_runs.sql` once, `schema up to date` after.
2. Check auth (expect `401` twice):
   ```bash
   U=https://api.runsteady.irlabs.nl
   curl -s -w ' %{http_code}\n' $U/run-ended -H 'Content-Type: application/json' -d '{}'
   curl -s -w ' %{http_code}\n' $U/run-received -H "X-Install-Id: $(uuidgen)" -H "Authorization: Bearer $(openssl rand -hex 32)" -d '{}'
   ```
3. Delete the old `Shared/SpikeSecrets.plist` (its token is gone from the server). Only to test against another relay: `Shared/RelayConfig.plist` (copy the `.example`).
4. Install on the iPhone and the Series 11 (`scripts/deploy`, watch by the usual ritual).
5. Phone: open Run Steady. Diagnostics (long-press the title on Today) → **Push relay (K3)**: `Registered as xxxxxxxx …yyyyyyyy (sandbox)`. Watch log (WC): `Relay install xxxxxxxx via context` (same id). Without that line the watch has no credentials and uploads nothing.

## 1. Smoke test (diagnostics upload)

1. Lock the phone. Watch: long-press the tortoise → **Run ended upload**, press the crown.
2. Phone sounds within seconds: "Welcome back! …". Watch log: `upload queued, reminder hh:mm`, then `sent …: 200 {"pushed": true, …}`.
3. Leave it. About 10 min later (next CRON tick, every 5 min): the reminder, "How was your run? …". Server: `reminder run=… status=200`.
4. Unlock, open Run Steady, Diagnostics → **Log delivered notifications**: two pushes, ids `<run id>` and `reminder-<run id>` (lowercase).

## 2. Real runs

Short runs are fine (a few minutes, any stage). Note for each: where the phone was, what sounded, the log lines.

| # | Setup | Expect |
|---|---|---|
| a | Phone **in reach** (pocket or table), unlocked or locked | One notification, from the phone itself. Watch: `the phone has it, no upload`. No push; the server only logs `run-received`. |
| b | Phone **out of reach**, at home, locked; watch on known Wi-Fi when back (or via Bluetooth) | The push as soon as the watch has a network; the phone's own prompt doesn't follow when it gets the run (`skipped: the relay's push is already there`). Server: `run-received` afterwards. |
| c | Like b, then **don't open** the check-in for 2 h (or end the run after 19:00 for the 08:00 case) | Exactly one reminder. If the phone got the run (unlocked once): the local one (`reminder-<run id>`, Notify log), the server dropped its own (`run-received`, no `reminder` line in Cockpit). If the phone stayed locked: the server's. |
| d | Like b, but unlock the phone and open Run Steady **before** the watch is back | The phone has nothing yet; when the run arrives (WC) and the push arrives too: in the foreground the push isn't shown (`Not shown (phone has the run)`); note what happens in the background. |
| e | Watch never had credentials (phone app not opened since install) | No upload (`no relay credentials from the phone yet`), behaviour as before K3. |

A double notification in a, b or d, or two reminders in c, is the thing to look for: note the order of the log lines on both devices and in Cockpit.

## 3. K2d trials still open

Phone locked, watch app suspended, note the time back in reach and when the push sounds.

1. **Back via the phone only**: watch Wi-Fi off (Settings → Wi-Fi), out of Bluetooth range for a few minutes, diagnostics upload there, back in reach. Does the queued upload go through the phone's connection?
2. **More than 5 min out of reach**: the same with ≥ 10 min away, Wi-Fi on. Does watchOS still send it soon after the watch is back?

## Results

_(date, devices, per trial: what sounded and when, relevant log lines, go / fix)_

### 2026-12-23, trial 2b: go

Series 11 and iPhone 14 Pro Max, v0.8.9 (261222.192749), real run of 43 min, phone at home, locked. From the phone's log only; watch log and Cockpit not checked.

- 07:50:08 run ended. 07:53:05 push delivered, phone still locked.
- 07:53:59 phone unlocked, the run arrived (WC). `Check-in prompt … skipped: the relay's push is already there`; `/run-received` 200.
- Check-in finished at 07:59, local reminder removed. At 10:30 still one notification in Notification Center: no server reminder.
