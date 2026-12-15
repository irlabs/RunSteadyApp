# Tasks

Open work, a one-line list of done tasks, and the decisions that still constrain the work. Full history and reasoning: grep [TASKS-ARCHIVE.md](TASKS-ARCHIVE.md) by task ID (e.g. `grep -n 'H13\.' TASKS-ARCHIVE.md`). When a task is done, move its full entry to the archive and leave a one-liner under Done.

## Active decisions

Superseded decisions and the full wording of these: TASKS-ARCHIVE.md. Phase 1d and Phase S decisions sit with their open steps below.

**Coach and rules**
- Code computes the facts, taps give the reasons, the coach (`claude-haiku-5-5`, default settings) asks and talks. Nothing changes the schedule from the model's reading of free text (typed check-in answers included); only taps or deterministic code. Why: the plan must stay predictable and safe.
- One exception: injury notes the model extracts may make the plan more careful (block an early step-up), never less. The extractor can open a note but never resolve one (that would loosen the plan); notes age out after ~3 weeks without a mention, or the runner deletes them in History.
- Coach notes show in the check-in only, not on Today (reason not recorded).
- Plan changes the rules propose (step back for long walks, early step-up, catching up) are offered on a card, never applied automatically; ignoring the card means the safe option (Stay steady / Keep mine). Why: the runner decides.
- Rule state (early step-ups, last step-back, declined step-ups) is derived from session history in the fold; nothing extra is stored. Why: nothing to store or sync, old data stays valid.
- Pain on any session counts, manual ones included.
- Every check-in ends with a choice: OK when the next session doesn't change, else Use this / Keep mine (Try it / Stay steady). The check-in counts as finished at that choice, not when the answers are saved; closing with X after the answers keeps it open on Today (H9, H10).

**Watch and phone**
- The watch works without the phone: it applies the gap rules itself with the shared RunSteadyKit code, so phone and watch must reach the same result from the same inputs; the phone's plan wins once it syncs (F15).
- Health permissions are per device: the phone's grant does not cover the watch (spike, F1). Ask only in the foreground: a request from a background launch hangs for hours and blocks what waits on it (H5).
- The effort score is written to Health by the phone only: the watch (watchOS 10) can't (F11).
- Heart rate zones are computed on the phone and sent with the plan; the watch's own date of birth is only a fallback (F9).
- Finished runs go as `sendMessage` (if reachable) + `transferUserInfo`; the phone dedupes by id. Never resend based on the message reply: it can time out when the phone did get the run (F10). The watch keeps unconfirmed runs and resends them when the phone comes back in reach (H6).
- While the phone is locked, WatchConnectivity and HealthKit hold the run until unlock, and nothing on the devices can wake it, so the on-device check-in comes on unlock; the server push (Phase K) gets around this (H6, H12).
- A plan that arrives before the watch model listens waits in the `Inbox`: WatchConnectivity activates at launch, before `onPlan` is set (G8).
- Watch audio ducks only while a cue sounds and restores when it ends; never leave the audio session active when nothing plays (H7).

**Check-in push (Phase K)**
- Scaleway `fr-par` (Serverless SQL isn't offered in `nl-ams`), deployed with `scw` scripts in `server/deploy/`; one public function `api` plus `push-cron`.
- Install credentials: the phone makes an install id + secret (Keychain), the server stores only a hash, the watch gets both via application context; App Attest waits for A1. Why: no accounts.
- No double notification: `apns-collapse-id` = run id in lowercase, which becomes the notification's identifier (the `apns-id` doesn't); the phone skips its own notification when that one is delivered. Swift's `uuidString` is uppercase: compare as `UUID`s. The reminder push needs its own collapse id (`reminder-<run id>`), or it replaces the first.
- Phone locked + watch worn: the push sounds on the watch, and is swallowed silently while the watch app is in front. Accepted: the wrist alert is enough.
- Push text via `aps.alert.loc-key`, so texts stay in the app's strings.
- Two reminder texts: not started → `checkin.reminder.*` (push and local); started, no plan choice yet → `checkin.unfinished.*`, local only (the phone has the run by then, so the server never needs it).
- The phone sends its APNs environment (`sandbox`/`production`) with `/register`; the server picks the host per install.
- Reminder rule (`ReminderRule`, shared by K1 and K3): run end + 2 h if that's 07:00–21:00 local, else 08:00. The watch computes `remindAt`; the server only obeys.
- Once the phone has the run it reports `/run-received` and the server drops its reminder; the local reminder covers it from then. The server reminder only covers "phone never unlocked".
- Retention: run rows purged 24 h after run end, installs after 90 days idle; logs hold ids and times only. Why: privacy (K5).
- The CRON must not wake the database: timed work gets a due marker in Object Storage (one object per job, never a shared "next due"), and the CRON opens the database only when one is due, plus daily at 03:00 UTC. A failed marker write is logged, not raised; if the CRON can't list the markers it skips the tick. Why: a 5-min CRON kept Serverless SQL awake (~€85/month) (K0d).
- Test devices: Series 11 and Series 5, both GPS only, so "push while still out running" (K5) can't be tested.

## Phase 1c: feedback from the R2 test round

- [ ] H14. **Logs: send only what's new, clean up what's been transferred.** Now every phone share writes the whole capped log (up to 2,000 entries) to a new `RunSteady-phone-log-<epoch>.jsonl`, so the files in `logs/` overlap almost entirely. The watch log (sent in full each time) replaces the phone's `diagnostics-watch-received.jsonl`, and the latest 5 traces go along with every share, so moving an AirDrop into `logs/` keeps asking to overwrite. Decided with Dirk (2026-12-15), no Mac-side merge script: (a) **Phone → Mac:** a share holds only the phone entries since the last *successful* share (share sheet completion `completed == true`; cancelled or failed shares mark nothing, so the next share includes those entries again). The phone keeps its log for the diagnostics view, but drops entries that were shared and are older than 2 days. (b) **Watch → phone:** "Send log to phone" sends only the entries since the last confirmed transfer (`session(_:didFinish:error:)` with no error). The phone appends them to its copy of the watch log (dropping exact duplicates: same time, category and message) instead of replacing it. The watch drops confirmed entries older than 2 days. The phone shares new watch entries the same way as its own, in a uniquely named `RunSteady-watch-log-<epoch>.jsonl`, not the fixed `diagnostics-watch-received.jsonl`. (c) **Traces:** the watch sends each trace once and deletes it once the transfer is confirmed and it's older than 2 days. The phone shares only traces it hasn't shared before, and deletes shared traces older than 2 days. Goal: every file an AirDrop brings is new, so moving it into `logs/` never overwrites. "Older than 2 days" goes by entry time (traces: the run's start time). The 2,000-entry cap and the Clear buttons stay. Put the pure part (which entries to send, which to drop, given the marks and now) in RunSteadyKit with tests (TDD); store the marks (last shared / last confirmed entry time, shared trace names) next to the log files. Device check: two shares in a row (the second only has the new lines), a watch log sent twice, a trace shared once, and after 2 days the device logs have shrunk.
- [ ] R3. **Device test round** (phone + Series 5, v0.8.7). Check: (H5) fresh install: Health asked once in the foreground, never twice; (H6/H12) run out of range: the watch summary shows the "when you're home" hint; the check-in arrives on unlock, with sound (log: `Settings: … sound=`); (H7) with music: it dips only at each chime and km cue and comes straight back after next; (H8) after the run, the trace reaches the phone (diagnostics → Watch run traces); compare with Fitness's km splits; (H9/H10) close the check-in while Steady is typing, reopen from Today; (H11) after a check-in with the watch app closed, Today says "Your watch gets it when you open Run Steady" after a minute.

## Phase 1d: mixed sessions and "Taste of next week"

Goal: a session can mix interval groups (e.g. 2 × 5 min run / 2 min walk, then 2 × 8 min run / 3 min walk) and hold a free exercise block (playground strength, tabata) between running. The plan can offer a "Taste of next week" as a gentler step-up. Discussed 2026-12-10.

### Decisions

- **Foundation stays:** warm-up → blocks → cool-down, always. Old schedules = one run-walk block; old stored/synced data decodes into that.
- **Blocks:** a schedule holds a list of blocks. Kinds:
  - **Run-walk:** `rounds × run / walk` (today's schedule). The last run of the last block has no walk after it (cool-down follows).
  - **Exercise:** free, soft-timed (e.g. 5 min), open-ended. Replaces the walk before it. Always uses the soft reminder (see below), plus a "+1 min" button on the watch. Running follows.
- **Reminders:** two global intervals, not per block: `reminderInterval` (6 s) for warm-up/run/walk/cool-down, `softReminderInterval` (30 s) for exercise.
- **Cool-down +1 min:** the cool-down screen gets a "+1 min" button next to Finish (same as exercise): it extends the target by 1 min, so the reminders wait until the new target.
- **Exercise blocks never count** in run analysis, structural walking, early step-up or `level(of:)`.
- **Mixed sessions count toward progression:** a good mix run is scored by `level(of:)` (2 × 5 + 2 × 8 = week 5) and can step the plan up.
- **Coach never builds schedules.** The plan offers a taste (code), or the runner asks for one in chat; the model only detects the request. Code builds the session; the runner's tap applies it.
- **When the plan offers a taste:**
  - (a) **earned by running extra:** after a run in the current week, the plan suggests a taste as *the* suggestion (Try it / Stay steady), not as a third option.
    - **Halfway:** a run block counts when it reached at least halfway from this week's run length to the taste's longer run length (= next week's run, except week 7 → 8: 20 min). Week 4: 5 min + 50% of 3 min = 6:30. Week 7: 15 min + 50% of 5 min = 17:30.
    - **Enough blocks:** at least half of the session's run blocks (rounded up) or at least 2, whichever is fewer: `min(2, ⌈rounds/2⌉)`.
    - **Same gate as the early step-up:** the runs were extended with "Felt good"; pain, discomfort or Tough block it.
    - **Versus the early step-up:** a full next-week run length (week 4: 8 min) in enough blocks → early step-up (`.advanceEarly`); halfway or more → taste.
    - **Early step-up gets stricter (changes the Phase 1 rule):** a session counts toward it only when enough blocks (`min(2, ⌈rounds/2⌉)`) reached a full next-week run length with "Felt good"; still 2 of the last 3 planned sessions, same blocks and limits. Smaller "Felt good" extensions now lead to a taste instead.
  - (b) after the runner declined the step-up to the next week twice in a row ("Maybe just a taste of 8 min?").
  - (b) is derived from history, nothing stored: the last 2 sessions of the current week each earned the step-up, yet the week stayed (declined or edited back). Sessions that didn't earn it (Tough, incomplete, pain) don't count.
- **Manual runs at the plan's level count:** a good run on your own schedule whose `level(of:)` equals the current week counts as a session of that week, for the step-up, early step-up and taste triggers. Below the plan: still ignored. Above: unchanged (`.advanceFromManual`).
- **Taste recipe** (`ProgressionPlan.taste(of:)`): keep the first half of the current week's rounds (rounded up). The rest use next week's run length, with walks 1 min longer than this week's. Week 4 → 2 × 5/2 + 2 × 8/3. Week 7 → 8 is special: 15 min run / 5 min walk / 20 min run.
- **After a taste:** a good taste run (completed, comfortable, not Tough, pain-free) offers the normal step-up to next week. A Tough or incomplete one keeps the current week, with no step-back. The taste is a plan session, not a manual one, so the step-up comes from this rule, not from `level(of:)` (15/5/20 scores only week 7 there).
- **Exercise transitions:** the walk before an exercise block drops; the exercise is the break.
- **Exercise in the record:** one segment with its actual length, shown in the run summary, inside the same running workout in Health.
- **Chat request limits:** at most one week ahead, never with pain or an open injury note. Into week 8 only as the special 15/5/20 taste.

### Steps

- [ ] M1. Model (TDD): `Schedule` = warm-up + `[Block]` + cool-down, `Block` = `.runWalk(rounds, run, walk)` | `.exercise(target)`. Backward-compatible Codable (old `run`/`walk`/`rounds` → one block). `plannedSegments`, totals, `summary` ("2 × 5 min / 2 min, then 2 × 8 min / 3 min"), `mergingClosingWalk`. Add `SegmentKind.exercise`.
- [ ] M2. `WorkoutEngine` (TDD): per-round targets from the blocks; second global `softReminderInterval` (30 s) next to `reminderInterval` (6 s): exercise always soft, run-walk always normal, not configurable per block; `+1 min` extends the exercise or cool-down target; extra rounds use the last run-walk block.
- [ ] M3. `RunAnalysis`, `StructuralWalking`, `EarlyStepUp`, `CheckInQuestions` (TDD): per-segment targets instead of `schedule.run` / `schedule.walk`; skip exercise segments.
- [ ] M4. `ProgressionPlan.level(of:)` (TDD): longest run block + total run time over run-walk blocks; test the mix = week 5.
- [ ] M5. Sync: bump `SyncProtocol.current` and `minimumWatch`.
- [ ] M6. Phone editor: one card per block, "Add run-walk block" / "Add exercise", delete/reorder; warm-up and cool-down fixed at the ends. Plan tab, Today, History and run summary show blocks.
- [ ] M7. Watch: run screen shows block progress, exercise screen (soft timer, +1 min, Next), cool-down screen gets +1 min next to Finish, next-up preview across blocks.
- [ ] M8b. Manual runs at the plan's level count as sessions of that week (TDD, `Progression.swift`); update existing tests.
- [ ] M8a. Early step-up (TDD): tighten `EarlyStepUp.swift` to the full next-week run length rule above; update existing tests.
- [ ] M8. Taste rule (TDD): `ProgressionPlan.taste(of:)` per the recipe above, incl. the special week 7 → 8 taste; good taste → step-up offer, Tough/incomplete → stay; derive declined step-ups from history; offer (a) (halfway-to-next-week trigger) and (b) as the card's suggestion, two options only; a new `Decision` "A taste" with a reason text.
- [ ] M9. Coach: prompt knows taste sessions and exercise blocks. The extractor returns `wants_taste`; code checks the chat-request limits and shows a tap card in the chat.
- [ ] M10. Demo data and UI tests: a mix session and an exercise block in `-demoSeed`; update both XCUITest walkthroughs.
- [ ] M11. Verify: `swift test`, both `xcodebuild test` schemes, a device run with an exercise block.

## Phase K: check-in push (LAUNCH K1–K5)

Goal: the phone announces the check-in (with sound) as soon as the watch is back in reach, locked or not, and reminds once if it's forgotten. Background in [LAUNCH.md](LAUNCH.md) K1–K5 and H12 above. Server code in [server/](server/README.md).

Decisions: see Active decisions above (Check-in push); full interview notes in the archive.

### Steps

- [ ] K0e. **Check the bill** on 2026-12-15 and later: "Serverless SQL Database – CPU consumption" should stop growing by ~€2.80/day. Cockpit: `cron` lines only when a marker was due and at 03:00 UTC; `marker … error=` or `markers=list failed` means a permission or preferred-project problem.
- [ ] K0f. **Database choice for prod: compare Managed PostgreSQL DB-DEV-S with Serverless SQL** (before K3f). Estimate 2026-12-14 (Scaleway pricing pages, Paris): Serverless SQL €0.13752/vCPU/h, at least 5 min per wake, 1 vCPU assumed → with due markers ~€1/month at 1 user, ~€6 at 10, ~€39 at 100, ~€99 at 1000, ~€100 (always awake) at 2000; assumes 13 runs/user/month, ~2.2 wakes per run, wakes spread evenly over the day. Managed PostgreSQL DB-DEV-S (2 vCPU, 2 GB) €0.0156/h ≈ €11.40/month flat, plus block storage (€0.0993/GB/month; minimum volume unknown, ~€1 guessed). Break-even ~15 users. Functions stay inside the free tier (400k GB-s, 1M requests) up to 2000 users; the bucket ~€0. Check: whether the "Cost Optimized" DB-DEV-S range suits production (SLA, shared vCPU?), its minimum volume, backups, how Functions reach it (no fixed egress IP: public endpoint, TLS + password, or a private network), the IAM/login model vs Serverless SQL's IAM keys, and migration (pg8000 and `migrations/` should work as they are). With a fixed-price database the due markers no longer save money (keep or drop them). Findings 2026-12-14: (1) production fit: the pricing page calls the *dedicated* vCPU range the one for production; DB-DEV-S is in the separate "Cost Optimized" table, so likely dev-grade. Shared vCPU and SLA coverage not confirmed (check https://www.scaleway.com/en/terms/sla/). Product page: 1 node = 1 dedicated VM, daily backups included. Cheapest dedicated: DB-PLAY2-PICO (1 vCPU, 2 GB) €0.0233/h ≈ €17/month → break-even ~20 users. (2) Minimum volume: not in Scaleway's docs; a third-party blueprint (Qovery) says 5 GB (≈ €0.50/month); volumes grow, never shrink; the console's create screen shows the real minimum. (3) Network: Functions can join a Private Network (no extra cost, one per function, egress only), and a managed DB can be attached to one after creation, so no public endpoint needed. Catch: the namespace must be created with VPC support (unknown for `runsteady-dev`; prod gets a new namespace anyway). Public endpoint + TLS + password also works, but can't be IP-limited (no fixed egress IP).
- [ ] K0g. **Observability: logs and metrics we can query ourselves.** Two sources in Cockpit (Grafana + Loki/Prometheus, project `runsteady`, `fr-par`): **logs** (7 days) for debugging, status and errors (`register`, `run-ended`, `push … status=`, `reminder`, `cron`, `rate-limit`); **metrics** (31 days) for usage and cost (Functions: requests/s, status codes, instances, CPU, memory, network; Serverless SQL: its own set). Today the CLI can't read either: no Cockpit token, the deploy key gets 403 (2026-12-15). Steps: (1) Dirk: create a Cockpit token with only the logs and metrics *query* scopes, kept outside the repo (like the deploy key). (2) `server/scripts/logs`: Loki query (LogQL) for the last n hours, filter on function/text, plain lines out, so "did the push go out?" is one command. (3) `server/scripts/metrics`: PromQL `query_range` with a chosen step (1h, or 5m/1m for finer), CSV out. First check in Grafana Explore which metric names exist, especially whether Functions have a duration metric (Functions bill on GB-s) and Serverless SQL CPU seconds (its main cost). Docs: https://www.scaleway.com/en/docs/serverless-functions/how-to/monitor-function/, https://www.scaleway.com/en/docs/serverless-sql-databases/how-to/monitor-database/.
- [ ] K0h. **Costs per day.** The Billing API / `scw billing consumption list` only give month-to-date cost per product (filter: project, category, month); no daily option found (2026-12-15). (1) Check the Cost Manager's API export (https://www.scaleway.com/en/cost-manager/): which granularity (day? hour? per resource?), how to get it from the CLI/API. If daily or finer: use that. (2) Otherwise: snapshot month-to-date consumption once a day (local cron or a script, not the app's own functions: that would need a billing key on the namespace) into a CSV, day cost = difference. Note how often Scaleway updates the running total. (3) Usage per hour → estimated cost per hour: K0g metrics × unit prices (as in K0f), compared against the daily real cost to check the estimate. Retention: collect regularly (logs 7 days, metrics 31 days).
- [ ] K3f. **Prod:** namespace `runsteady-prod`, move `API_HOSTNAME` (api.runsteady.irlabs.nl) from dev to prod (server/deploy/README.md), logs and cost alerts, privacy (K5) noted for L1/L6. **Not now: do it just before the TestFlight beta (LAUNCH B1)**, since TestFlight builds talk to api.runsteady.irlabs.nl; until then dev keeps the hostname and K3g runs against dev. Prepared 2026-12-13: checklist in [server/deploy/README.md](server/deploy/README.md) "Production (K3f)" (Dirk: run the deploys, change the CNAME); K5 noted at L1/L6 in LAUNCH.md. `prod.env` also needs `DB_APP_ACCESS_KEY` (K0d), or the prod CRON runs hourly.
- [ ] K3g. **Device test round** with the full relay: the push while locked, no double notification when the phone is open, reminder once (server or local, never both). Plus the K2d trials still open: back via the phone only (watch Wi-Fi off), and > 5 min out of reach. Steps: [docs/k3-push-relay-test.md](docs/k3-push-relay-test.md).

## Phase S: settings page

Goal: a Settings screen on the phone for coach tone, default warm-up/cool-down, voice, motivational reminders and usage feedback. The watch gets what it needs with the plan and keeps working without the phone.

### Facts from the code (2026-12-13)

- Warm-up/cool-down are hard-coded at 300 s in the automatic plan (`Progression.swift:36`). Manual schedules set their own in `ScheduleEditorView` (0–15 min, 1-min steps).
- Voice is hard-coded on the watch: Daniel (en-GB) in `RunSteadyWatch/Cues.swift:13`, chosen in the F5 voice lab.
- Coach tone lives in the `Coach.swift` system prompt ("warm and calm"). Model runs at default settings (Coach memory decision).
- No settings store yet: no `@AppStorage`/`UserDefaults` in either app.

### Decisions (2026-12-14)

1. **Coach style** (= LAUNCH N5): 5 steps, cautious ↔ adventurous. Paid tier only; free tier gets the fixed middle profile; the slider shows greyed out with an upgrade hint (opens the paywall, P2). The level tells the AI how boldly to adjust the next run's schedule, through C5: the AI proposes, RunSteadyKit validates against hard limits (max step-up, pain/gap never step up) and falls back to the rule's session. Matches the CLAUDE.md rule (AI proposes, code checks against hard limits).
2. **Default warm-up/cool-down:** used for every automatic or AI-made plan. Manual schedules keep their own values; the editor isn't prefilled from it.
3. **Voice locales:** check on the Series 5 and 11 which compact English voices exist before choosing the list and the fallback (ST7).
4. **Motivational reminders:** after 3 days without a run, then once more at 7 days. No more after that. Off by default, none while a check-in is pending, a run resets both.
5. **Usage feedback:** anonymous counters **and** coach transcripts, sent to the Scaleway `api` function. Fully opt-in, off by default, only offered with the AI coach (paid + AI consent N6). Feeds LAUNCH B3, L1, L2. Opt-out deletes everything stored for that install. What was already learned from it stays: changed rules, prompts and eval scenarios. Rules for that: transcripts never go into the repo or the C2 set as they are, only as rewritten cases with no ids, dates or personal details. Counters are stored only as aggregates. Privacy text (L1) says so: "opting out deletes your data; improvements already made from anonymised data stay" *(verify wording with GDPR, Recital 26)*. Raw data is kept 90 days (purged by `push-cron`, like idle installs).

### Steps

- [ ] ST1. **Settings model** in RunSteadyKit (TDD): `AppSettings` struct, `Codable`, defaults (tone middle, warm-up/cool-down 5 min, voice en-GB, reminders off, feedback off), decoding tolerant to missing keys so older stored values load.
- [ ] ST2. **Phone store:** persist `AppSettings` (UserDefaults/`@AppStorage` or SwiftData, pick one), observable from `AppModel`.
- [ ] ST3. **Settings screen** (`RunSteady/SettingsView.swift`): entry point (gear on Today or a tab in `RunSteadyApp.swift:323`), sections Coach / Run / Voice / Notifications / Privacy. Tone as a discrete slider with labels; minute steppers like the schedule editor; locale picker; two toggles. Footer: app version. Move the hidden diagnostics entry here? (decide).
- [ ] ST4. **Sync to watch:** add settings to the application context next to the plan (`Shared/Connectivity.swift`). Watch stores the last received settings, uses defaults without a phone. Bump `SyncProtocol.current` if the payload change is breaking.
- [ ] ST5. **Default warm-up/cool-down** (TDD): `Progression` (and later the C5 AI plan) takes them as input instead of 300; plan re-sent on change. Manual schedules untouched.
- [ ] ST6. **Coach style slider** (needs P1 subscription state and C5): 5-step slider, paid only. Level goes into the coach prompt and the C5 steering request; validation in RunSteadyKit stays the same at every level (TDD: hard limits hold at level 5). Free tier: fixed middle profile, slider greyed out with an upgrade hint.
- [ ] ST7. **Voice locale on the watch:** `Cues.voice` from settings with fallback (decision 3); preview button on the phone? (the phone's voices differ from the watch's). Check in watch diagnostics which voices exist.
- [ ] ST8. **Motivational reminders:** rule in RunSteadyKit (TDD, next to `ReminderRule`/gap rule): last run + 3 days and + 7 days, same day window as `ReminderRule`, both rescheduled after every run (and when turned on); local notifications only, request notification permission when turned on (not at launch), texts in `Localizable.strings`, cancel all when turned off.
- [ ] ST9. **Usage feedback:** toggle shown only with the AI coach active. Consent text. Server: route on `api` (install auth, rate limit), tables for counters and transcripts, 90-day purge in `push-cron` (its daily 03:00 pass; the other ticks only open the database for a due marker, K0d), delete on opt-out. Phone: queue and send. Update B3, L1, L2 in LAUNCH.md.
- [ ] ST10. **Tests:** UI test walkthrough opens Settings and changes each value; demo launch args keep working; `swift test` + both `xcodebuild test` schemes.
- [ ] ST11. **Device check:** changed voice and warm-up arrive on the watch, also when the watch starts a run without the phone near.

## Phase 2: design and polish

Needs design work and decisions from Dirk first. Source: [docs/design-ideas-v1.md](docs/design-ideas-v1.md).

- [ ] F3. **Arc progress** instead of the flat bar: a 270° arc along the screen edge, filling clockwise from 7:30 to 4:30 (25% open at the bottom); time and phase pill inside. Overtime: the full arc pulses or changes tint.
- [ ] D1. Add darker text colours (`brandText`, `runText`, `walkText`, `warmText`, `coolText`, `heartText`) to `Shared/Theme.swift`; use them for chip and label text on light backgrounds.
- [ ] D2. Watch buttons: ink label on warm-up yellow (and consider it on walk blue).
- [ ] D3. Add an emotion setting to `TortoiseView` (happy, proud, focused, thinking, encouraging, concerned, resting) plus mono-white and mono-ink versions; connect each to its moment.
- [ ] D4. Fixed schedule strip sizes (18 / 14 / 8 pt) and a live strip state (done solid, current outlined, upcoming 30%).
- [ ] D5. PAUSED pill on the watch, replacing the phase pill while paused.
- [ ] D6. Empty state for History (resting Steady, one line, primary button).
- [ ] D7. Run-in-progress card on Today while the watch is running.
- [ ] D8. Inline notice card for watch-version and sync alerts instead of a pop-up.
- [ ] D9. Dark mode check of brand tints on #1C1C1E.
- [ ] D10. **Heart rate zones, designed properly** (follow-up to F9, which shipped a first version: a 7 pt dot + "bpm · Z3" next to the bpm value, zone colours in `Color.zone` in `Shared/Theme.swift`). Revisit how the zone shows on the watch (dot, ring, tinted value, or part of the arc from F3), the five zone colours (fit with the run/walk/warm-up/cool-down palette, readable in sunlight, distinct for colour-blind eyes), and whether below-zone-1 needs its own look. Possibly a zone view on the phone and editable zones there (the format already allows it).

## Done

Full entries in TASKS-ARCHIVE.md, same IDs. Dates: when the task was marked done.

**Coach memory and run analysis** (steps 1–16 there, now CM1–CM16)
- [x] CM1. **Coach:** drop `fallbacks` and the server-side-fallback beta header. Done 2026-11-15
- [x] CM2. **Rule fixes:** gap clock from the last session of any kind; manual sessions don't move the week; pain on any session counts. Done 2026-11-15
- [x] CM3. **Run analysis:** per-run deviations from `SegmentRecord`s, with a noise threshold. Done 2026-11-15
- [x] CM4. **`DeviationReason`** enum, reasons stored on `CheckIn`. Done 2026-11-15
- [x] CM5. **Structural walking** rule. Done 2026-11-16
- [x] CM6. **Early step-up** `.advanceEarly`. Done 2026-11-16
- [x] CM7. **Check-in UI:** deviation questions with reason buttons; "One-off or keep it easier?". Done 2026-11-16
- [x] CM8. **`CoachNote`** model; a sore knee answer opens an injury note. Done 2026-11-16
- [x] CM9. **Note extraction:** second Haiku call returns `{new_notes, resolve_ids}`. Done 2026-11-16
- [x] CM10. **Coach prompt:** open notes, recent runs, deviations, early step-up eligibility. Done 2026-11-16
- [x] CM11. **History:** show and delete coach notes. Done 2026-11-16
- [x] CM12. **Verify:** `swift test` + both `xcodebuild test` schemes. Done 2026-11-16
- [x] CM13. **Plan re-send:** phone re-sends the active plan; watch queues a plan received mid-run. Done 2026-11-16
- [x] CM14. **Plan tab** shows the active manual schedule. Done 2026-11-16
- [x] CM15. **Manual runs above the plan** step it up one week at a time. Done 2026-11-16
- [x] CM16. Superseded by F10. Done 2026-11-21

**Phase 0: device spike**
- [x] S1. **Diagnostics log** (`os.Logger` + JSON-lines file). Done 2026-11-20
- [x] S2. **Hidden diagnostics screens** on watch and phone. Done 2026-11-20
- [x] S3. **F1 permission check** (does the phone's Health grant cover the watch?). Done 2026-11-20
- [x] S4. **F5 voice lab** on the watch. Done 2026-11-20
- [x] S5. **F10 fake run** (test record over every delivery path, test workout). Done 2026-11-20
- [x] S6. **Run the device checks** for S5; results in docs/spike-results.md. Done 2026-11-21
- [x] F1. **Permissions up front:** watch welcome screen; each device asks for itself. Done 2026-11-21
- [x] F5. **Softer voice:** en-GB Daniel. Done 2026-11-21
- [x] F10. **Push notification after a run:** message + userInfo, phone dedupes. Done 2026-11-21

**Phase 1: fixes and UX improvements**
- [x] F2. **Big time counts down** to `0:00`, then counts up from `+0:01`. Done 2026-11-21
- [x] F4. **Repeating cue:** chime + haptic every 6 s past the target. Done 2026-11-21
- [x] F7. **Watch start summary on one line.** Done 2026-11-21
- [x] F8. **Small values while running:** time, heart rate, pace or km. Done 2026-11-21
- [x] F9. **Heart rate zone colour** (zones from the phone). Done 2026-11-21
- [x] F11. **Effort slider** as the first check-in question, written to Health. Done 2026-11-21
- [x] F12. **Free text on the check-in questions.** Done 2026-11-21
- [x] F13. **"Keep mine" looks disabled:** clearly enabled secondary style. Done 2026-11-21
- [x] F14. **Suggestion with a manual schedule:** compact card, Ignore / Use this. Done 2026-11-21
- [x] F15. **Gap rules on the watch.** Done 2026-11-21
- [x] R1. **Device test round** (Series 5, real run). Done 2026-11-22

**Phase 1b: feedback from the 2026-11-22 run**
- [x] G1. **Voice speed back to 0.5.** Done 2026-11-25
- [x] G2. **Reminder haptic not felt:** haptic 0.3 s before the chime. Done 2026-11-25
- [x] G3. **Drop the "Z3" label** next to the heart rate. Done 2026-11-25
- [x] G4. **Run summary after the notification.** Done 2026-11-25
- [x] G5. **Effort slider needs a real slide.** Done 2026-11-25
- [x] G6. **Check-in chat sticks to the bottom.** Done 2026-11-25
- [x] G7. **No walk after the last run in the schedule.** Done 2026-11-25
- [x] G8. **New planned session didn't reach the watch:** plans wait in an `Inbox`. Done 2026-11-25
- [x] G9. **Show the watch's real plan state on Today.** Done 2026-11-25
- [x] G10. **Decide the next session at the end of the check-in.** Done 2026-11-25
- [x] G11. **"Done" becomes a close (X) button.** Done 2026-11-25
- [x] R2. **Device test round** (Series 5, v0.8.6): G1, G2, G4, G7, G8/G9 all work. Done 2026-12-15

**Phase 1c: feedback from the R2 test round**
- [x] H1. **Suggestion above the manual session on Today.** Done 2026-12-07
- [x] H2. **Effort slider doesn't jump.** Done 2026-12-07
- [x] H3. **Scroll to the end when the wrap-up arrives.** Done 2026-12-07
- [x] H4. **Suggestion card pinned at the bottom of the check-in.** Done 2026-12-07
- [x] H5. **Health asked twice on the phone:** ask only in the foreground. Done 2026-12-07
- [x] H6. **Check-in notification only after unlocking:** watch resends unconfirmed runs. Done 2026-12-07
- [x] H7. **Duck only while a cue sounds.** Done 2026-12-07
- [x] H8. **First km cue comes late:** per-run GPS/distance trace. Done 2026-12-07
- [x] H9. **Every check-in ends with a confirm.** Done 2026-12-07
- [x] H10. **Closing (X) keeps the check-in open.** Done 2026-12-07
- [x] H11. **Calmer "Sending to your watch…".** Done 2026-12-07
- [x] H12. **Check-in arrives on unlock; say so on the watch.** Done 2026-12-09
- [x] H13. **Check-in stepped back unasked:** fold resumes at the run's session. Done 2026-12-09

**Phase K: check-in push**
- [x] K0a. **Scaleway setup.** Done 2026-12-13
- [x] K0b. **APNs setup.** Done 2026-12-13
- [x] K0c. **Deploy scripts** (`server/deploy/`). Done 2026-12-13
- [x] K1. **Local reminder.** Done 2026-12-13
- [x] K1b. **Reminder for an unfinished check-in.** Done 2026-12-13
- [x] K2a. **Spike server.** Done 2026-12-13
- [x] K2b. **Spike phone.** Done 2026-12-13
- [x] K2c. **Spike watch.** Done 2026-12-13
- [x] K2d. **Device test:** go. Done 2026-12-13
- [x] K3a. **Storage:** schema, migrations, purge. Done 2026-12-13
- [x] K3b. **Auth:** install id + hashed secret, rate limits. Done 2026-12-13
- [x] K3c. **Relay:** `/run-ended`, `/run-received`, CRON reminders. Done 2026-12-13
- [x] K3d. **Phone:** install credentials, register, skip-if-delivered. Done 2026-12-13
- [x] K3e. **Watch:** upload at the end of a real run. Done 2026-12-13
- [x] K0d. **Database cost: due markers.** Done 2026-12-14
