# K2 spike: watch → relay → push, device test (K2d)

Question: when the watch comes back in reach after a run, does the phone sound the check-in push within 5 minutes, locked, with the watch app suspended? Go/no-go for K3. Plan: [TASKS.md](../TASKS.md) Phase K.

Pieces: the watch's background upload (K2c, watch diagnostics), `POST /run-ended` on the dev relay (K2a), and the phone's APNs registration (K2b). Everything logs: watch and phone under **Spike** / **Push**, the server in Cockpit.

## 0. Once: deploy and install

1. Server, in your own terminal (needs `scw`):
   ```bash
   cd server && deploy/deploy dev
   ```
   New: a **schema** step (creates `spike_devices` with the deploy key). Then check auth and the delay log (token from `deploy/dev.env`):
   ```bash
   T=$(grep '^RUNSTEADY_SPIKE_TOKEN=' deploy/dev.env | cut -d= -f2-)
   B="{\"run_id\":\"$(uuidgen)\",\"ended_at\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}"
   U=https://api.runsteady.irlabs.nl/run-ended
   curl -s -w ' %{http_code}\n' $U -H 'Content-Type: application/json' -d "$B"                                 # no token
   curl -s -w ' %{http_code}\n' $U -H 'Authorization: Bearer wrong' -H 'Content-Type: application/json' -d "$B" # wrong token
   curl -s -w ' %{http_code}\n' $U -H "Authorization: Bearer $T" -H 'Content-Type: application/json' -d "$B"    # spike token
   ```
   (Quote the grep pattern: zsh reads a bare `^…` as a glob.) Expect `401`, `401`, then `{"delay_s": 0.x, "devices": 0, "pushes": []} 200` (no phone registered yet). A 500 here, with `permission denied` or `relation … does not exist` in the logs, means the schema step didn't take.
2. `Shared/SpikeSecrets.plist` (gitignored) holds the spike token. Both apps need it; without it the logs say `no spike token`.
3. Install on the iPhone and the **Series 11**: `scripts/deploy`, watch by the usual ritual.
4. Phone: open Run Steady, allow notifications. Diagnostics (long-press the title on Today) → **Push (K2)** must say `Registered …xxxxxxxx (sandbox)`. If it doesn't, the log says why.

## 1. Smoke test (in reach)

1. Lock the phone.
2. Watch: long-press the tortoise → **Run ended upload**.
3. The phone should sound within seconds: "Welcome back! How was your run? …"
4. Watch log (Spike): `upload queued`, then `sent, N s after the end …: 200 {"delay_s": …, "pushes": [{"status": 200, …}]}`.
5. Unlock and open Run Steady. The phone log (Push): `Delivered: id=… run=… id==run: yes/NO`. First smoke test (2026-12-13, `apns-id` only): `NO`, the phone gave a random id. The push now also carries `apns-collapse-id` = run id: does the id match now? Note both values. Tapping it opens "Run not found" (the spike's run id has no run), which is expected.

## 2. Trials (phone locked, watch app suspended)

Every trial: phone locked on the table, Run Steady not in the foreground on the watch (press the crown after tapping, so it's suspended). Note the clock time **back in reach** and when the push **sounds**.

**Out of reach**, two ways:
- **Walk**: phone stays home, you take the watch out of Bluetooth range *and* off known Wi-Fi (around the block). Tap **Run ended upload** there, press the crown, wait ≥ 5 min, walk back.
- **Quick (Airplane mode)**: watch Control Center → Airplane mode on, tap **Run ended upload**, press the crown, wait ≥ 5 min, Airplane mode off. Back in reach = Airplane mode off. Do a walk trial at least once to compare.

**Back in reach**, two ways:
- **(a) known Wi-Fi only**: before coming back, phone Settings → Bluetooth **off** (Settings, not Control Center). The watch can only use the home Wi-Fi. Bluetooth back on afterwards.
- **(b) phone only**: watch Settings → Wi-Fi off (or somewhere without known Wi-Fi, phone in your pocket). The watch can only go through the phone over Bluetooth.

Aim for 3 trials each of (a) and (b).

| # | Way out | Back via | Back at | Push sounded | Delay (min) | Sound while locked? | Server `delay_s` | id==run |
|---|---|---|---|---|---|---|---|---|
| 1 | | a | | | | | | |
| 2 | | a | | | | | | |
| 3 | | a | | | | | | |
| 4 | | b | | | | | | |
| 5 | | b | | | | | | |
| 6 | | b | | | | | | |

Server `delay_s` = time from the tap to the upload's arrival; it's in the watch log's `sent …` line and in Cockpit (`run-ended run=… delay_s=…`).

**Go:** in most trials the push sounds within 5 min of being back in reach, while locked, and `id==run: yes`.

## 3. Logs

Watch diagnostics → Send log to phone, then phone diagnostics → share (both logs) → AirDrop, into `logs/` or the chat. Server: Scaleway console → Functions → `runsteady-dev` → `api` → Logs (lines `run-ended`, `push`).

Worth noting from the watch log: whether `Woken for upload events` appears (watchOS relaunched the app for the result) and how long after the end `sent` came.
