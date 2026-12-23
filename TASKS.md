# Tasks

Open work, a one-line list of done tasks, and the decisions that still constrain the work. Full history and reasoning: grep [TASKS-ARCHIVE.md](TASKS-ARCHIVE.md) by task ID (e.g. `grep -n 'H13\.' TASKS-ARCHIVE.md`). When a task is done, move its full entry to the archive and leave a one-liner under Done.

## Active decisions

Superseded decisions and the full wording of these: TASKS-ARCHIVE.md. Phase 1d and Phase S decisions sit with their open steps below.

**Coach and rules**
- Code computes the facts, taps give the reasons, the coach (`claude-haiku-5-5`, default settings) asks and talks. Nothing changes the schedule from the model's reading of free text (typed check-in answers included); only taps or deterministic code. Why: the plan must stay predictable and safe.
- One exception: injury notes the model extracts may make the plan more careful (an open note holds any step-up, early or regular, keeps a schedule of the runner's own that's no harder, and counts as pain for the coach: no schedule-editor tip; J3), never less. The extractor can open a note but never resolve one (that would loosen the plan); notes age out after ~3 weeks without a mention, or the runner deletes them in History.
- The complaint question names the last mentioned open injury note and its slider answers it: 3+ = a mention, 2 or less = a good run, 3 good runs in a row close it. The coach never asks about notes, and an AI "it's over" for an injury counts as nothing (T17). A typed answer there never counts as "none": a moved slider is the score, else the check-in asks for it (T16).
- Coach notes show in the check-in only, not on Today (reason not recorded).
- Plan changes the rules propose (step back for long walks, early step-up, catching up) are offered on a card, never applied automatically; ignoring the card means the safe option (Stay steady / Keep mine). Why: the runner decides.
- Rule state (early step-ups, last step-back, declined step-ups) is derived from session history in the fold; nothing extra is stored. Why: nothing to store or sync, old data stays valid.
- Progress is judged on what was run, not on what was planned: pain-free extra rounds and longer runs count as progress (2 of the last 3 runs), complaints, shortened runs and long walks count against. The plan is the proposal, the result is the evidence. Own runs score onto a plan session (Settle, Stretch, test, goal), not a week; at most one week past the current session per step, when 2 of the last 3 good own runs reach it (T14). Good = checked in, so the watch alone never counts own runs.
- Complaints count on any session, manual ones included (as the plan's Settle): the score table of Phase T (TASKS-ARCHIVE.md; 3 = same session, 4+ = an easier week's Easy, 7+ = week 1). Old `knee` answers map to 1/3/5 (T6).
- The 10-week plan (Phase T, session table in TASKS-ARCHIVE.md): each week a Settle, a Stretch (week 6: the test) and an optional Easy (week 10: Stretch, Easy, Goal); the fold places every planned run where it ran and moves on by role. The taste (M8) is retired: the Stretch is the built-in taste; two kept-off step-ups offer a half step (T7). Day counts start to start with 4 h grace (`DayCount`).
- Every check-in ends with a choice: OK when the next session doesn't change, else Use this / Keep mine (Try it / Stay steady). The check-in counts as finished at that choice, not when the answers are saved; closing with X after the answers keeps it open on Today (H9, H10). Every check-in proposes the rules' next session again, also one kept off before (a Keep mine holds until the next run), and Steady names the session the card shows (J3, `NextChoice`).
- Rest: a run started less than 44 h after the previous run (any kind, start to start, `RestRule`) doesn't count toward stepping up (`.restFirst`); Today and the watch start screen show "Rest day • wait until …" until then (J4). Why: tendons need about 48 h; beginner plans space runs that way.
- New decisions go to the watch as an older one (`Decision.wire`), since older watches drop the whole `PlanInfo` on an unknown value.

**Watch and phone**
- The watch works without the phone: it applies the gap rules and the optional Easy's window itself, and after a run the phone hasn't decided on yet it folds its own runs with the same rules (no check-ins: completed = went well), all with the shared RunSteadyKit code, so phone and watch must reach the same result from the same inputs; the phone's plan wins once it decides after the watch's last run (F15, T4).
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
- Phone locked + watch worn: the push sounds on the watch. While the watch app is in front, watchOS hands it to the app (`willPresent`): the watch announces it itself (own text, sound, haptic) and returns `[]`; the push stays unread on the phone (J1). Fallback: `/run-ended` `pushed: true` with the app in front.
- Push text via `aps.alert.loc-key`, so texts stay in the app's strings.
- Two reminder texts: not started → `checkin.reminder.*` (push and local); started, no plan choice yet → `checkin.unfinished.*`, local only (the phone has the run by then, so the server never needs it).
- The phone sends its APNs environment (`sandbox`/`production`) with `/register`; the server picks the host per install.
- Reminder rule (`ReminderRule`, shared by K1 and K3): run end + 2 h if that's 07:00–21:00 local, else 08:00. The watch computes `remindAt`; the server only obeys.
- Once the phone has the run it reports `/run-received` and the server drops its reminder; the local reminder covers it from then. The server reminder only covers "phone never unlocked".
- Retention: run rows purged 24 h after run end, installs after 90 days idle; logs hold ids and times only. Why: privacy (K5).
- The CRON must not wake the database: timed work gets a due marker in Object Storage (one object per job, never a shared "next due"), and the CRON opens the database only when one is due, plus daily at 03:00 UTC. A failed marker write is logged, not raised; if the CRON can't list the markers it skips the tick. Why: a 5-min CRON kept Serverless SQL awake (~€85/month) (K0d).
- Functions time out at 90 s, and the apps' relay requests wait as long. Why: a cold call (instance start, then Serverless SQL wakes) ran past 30 s and got a 504 while the work still finished (K3h).
- Test devices: Series 11 and Series 5, both GPS only, so "push while still out running" (K5) can't be tested.

## Phase 1d: mixed sessions and "Taste of next week"

Goal: a session can mix interval groups (e.g. 2 × 5 min run / 2 min walk, then 2 × 8 min run / 3 min walk) and hold a free exercise block (playground strength, tabata) between running. The plan can offer a "Taste of next week" as a gentler step-up. Discussed 2026-12-10.

### Decisions

- **Foundation stays:** warm-up → blocks → cool-down, always. Old schedules = one run-walk block; old stored/synced data decodes into that.
- **Blocks:** a schedule holds a list of blocks. Kinds:
  - **Run-walk:** `rounds × run / walk` (today's schedule). The last run of the last block has no walk after it (cool-down follows).
  - **Exercise:** free, soft-timed (e.g. 5 min), open-ended. Replaces the walk before it. Always uses the soft reminder (see below), plus a "+1 min" button on the watch. Running follows.
- **Reminders:** two global intervals, not per block: `reminderInterval` (6 s) for warm-up/run/walk/cool-down, `softReminderInterval` (30 s) for exercise.
- **Cool-down +1 min:** the cool-down screen gets a "+1 min" button next to Finish (same as exercise): it extends the target by 1 min, so the reminders wait until the new target.
- **Exercise blocks never count** in run analysis, structural walking, early step-up or own-run scoring (`position(of:)`).
- **Mixed sessions count toward progression:** a good mix run is scored by `position(of:)` (2 × 5 + 2 × 8 = week 5's Settle) and can step the plan up.
- **Coach never builds schedules.** The plan offers a half step or an early step-up (code); the runner's tap applies it.
- **Taste retired (T7, 2026-12-19):** the Stretch is the built-in taste; after the step-up was kept off twice the plan offers a half step (next week's Stretch, runs capped halfway); M9's chat request is gone. Early step-up: a Stretch that went long with "Felt good" in enough runs (`min(2, ⌈rounds/2⌉)`) to next week's step length offers next week's Stretch. Superseded wording: TASKS-ARCHIVE.md, Phase 1d.
- **Own runs score a plan session (T14):** `ProgressionPlan.position(of:)`, on what was run; see Active decisions.
- **Exercise transitions:** the walk before an exercise block drops; the exercise is the break.
- **Exercise in the record:** one segment with its actual length, shown in the run summary, inside the same running workout in Health.

### Steps

- [ ] M11. Verify: `swift test`, both `xcodebuild test` schemes, a device run with an exercise block. 2026-12-15: `swift test` (291) and both schemes pass (watch `testFullSession` once crashed inside XCTest’s automation support, "quarantined due to high logging volume", passed on rerun). 2026-12-19 rerun: `swift test` (291) and iOS scheme pass; watch `testFullSession` again failed once ("Lost connection to the application"), passed on rerun alone. **Open:** device run with an exercise block (+1 min, 30 s reminders, exercise in the Health workout and run summary) and a mix. Taste offer dropped from the device check (2026-12-19): T7 retired it.

## Phase DR: diagnostics reports

Goal: enough real cases to judge whether `ProgressionPlan.position(of:)`, the rules and the coach behave right. After every check-in the phone records a replayable report; with consent (opt-in) it goes to the server, stored encrypted. The runner can also report a problem with a run from History. Replaces the transcript part of ST9. Discussed 2026-12-21.

### Decisions (Dirk, 2026-12-21)

- **For everyone, off by default** (free tier too: the rules and `position(of:)` run there, the scripted coach's Q&A still counts). Until ST3 exists the switch lives in the hidden diagnostics screen, stored in UserDefaults under the key ST1's `AppSettings` will use. **TestFlight needs a visible switch** (ST3, or at least a minimal Privacy row) before the first external build (LAUNCH B1).
- **One report per check-in, final at the choice** (Use this / Keep mine / OK). If the runner chats on after the choice, it's final when the check-in closes (X); if the app dies in between, when the next run arrives. Later chat lines are part of the Q&A. Check-ins without a choice get no report (their runs show in the next report's history).
- **Before snapshot when the check-in starts**, stored with the session; never recomputed. Why: in Phase CI the coach may change the runner's progress and the plan itself, so the fold can't rebuild the earlier state.
- **Replayable:** each report holds the full session records, check-ins and chats of the last 4 weeks (all data, laid out as in the app, not just what today's rules read), so changing a rule from "last 3 runs" to 5 or 8 needs no new data.
- **Contents:** all settings (app + watch version and build, `SyncProtocol`, `planVersion`, coach mode: model id or scripted + `promptVersion`, active manual schedule, dismissed suggestion, `structuralDeclinedAt`, heart rate inputs as age only, time zone, device model and OS of phone and watch, `AppSettings` once ST1 lands); the planned schedule; the actual run; the **complete plan** (every week and session with its full schedule, not just the current step) and the runner's progress in it, before and after (Dirk, 2026-12-22: in Phase CI the chat can change the plan itself, e.g. a longer warm-up, 8 weeks instead of 10, 5 km instead of 30 min; the report must show the plan before the chat and the possibly changed one after it); the injury notes, before and after; the whole Q&A (coach and runner); the proposed plan; the accepted plan and which choice was made.
- **Always recorded locally, kept 3 weeks** (by finalize time, sent or not). Turning the switch on sends every unsent report in that window, also those from while it was off. Why: someone who just saw something strange turns it on, and only the earlier data shows what happened. The consent text says so: "Turning this on also sends your reports from the last 3 weeks."
- **Reporter id:** a random id the phone makes the first time the switch goes on, kept across off and on again, separate from the K3 install id (requests authenticate with the install credentials; the bucket holds only the reporter id, so reports and push data share no key).
- **Off = deleted:** turning the switch off deletes everything stored under the reporter id on the server and drops unsent local reports from the upload queue (GDPR consent text, ST9).
- **Server storage:** its own private bucket `runsteady-reports`; the `api` function encrypts each report with AES-GCM (key as a function secret, outside the repo) before storing, whatever Scaleway's own encryption does. Kept 180 days (bucket lifecycle rule, no CRON work). Rewritten cases with no ids, dates or personal details may become test fixtures without limit (ST9's rule).
- **Upload one report at a time** (idempotent `PUT` per report: progress survives, no body-size limits, no 90 s cold-start timeout on a batch): after finalize, on app launch/foreground, and when the switch turns on (backlog oldest first). Network error or 5xx: stop, retry on the next foreground. 4xx on one report (too big, schema rejected): mark it `rejected`, keep it locally, log it in diagnostics, go on with the next. No background URLSession. The watch sends nothing; its runs reach reports through the phone's history.
- **Runner's feedback only from History, never in the chat:** "Report a problem to the developer" on a session that still has a local report. Why: feedback in the check-in would look like it steers the coach, which it can't (only a later fix for everyone can). Text under the field: "This doesn't change your plan or the coach. It helps us fix the app." Stored as its own object next to the report (the report stays as finalized; several per session allowed). With the switch off, tapping it asks "Feedback is sent with this run's diagnostics report. Turn on diagnostics reports?" [Turn on and send] / [Cancel].

### Steps

- [ ] DR8. **Verify:** `swift test`, `uv run pytest`, both `xcodebuild test` schemes; device round: switch on with a backlog (all sent), a few runs (one report each, final at the choice), feedback from History, `pull` + `ReportReplay` on my own reports, switch off (server prefix gone).
  - Done 2026-12-21: `swift test` (375), `uv run pytest` (118 + 7 skipped), all UI tests of both schemes; three back-dated runs on paired simulators against a local server: consent, one report per check-in, feedback, `pull`, `ReportReplay` (48 of 48 checks the same), switch off (prefix gone). Report: [docs/dr-walkthrough-2026-12-21.pdf](docs/dr-walkthrough-2026-12-21.pdf).
  - Deployed to dev 2026-12-22 (bucket, 180-day rule, routes). First try took the whole API down: `cryptography` was packaged for glibc, the runtime is Alpine (musl); `scripts/package` now builds for musl and refuses glibc files.
  - Done 2026-12-22 on the real server (DR10): same three runs, reports encrypted in the bucket, `pull`, JSONs identical to the phone's, `ReportReplay` (57 of 57 checks the same), off deletes, on sends again. Report: [docs/dr-walkthrough-2026-12-22.pdf](docs/dr-walkthrough-2026-12-22.pdf). One simulated reporter (`e08699b1…`, runs of 16, 18 and 20 Dec) stays in the dev bucket until its 180 days are over.
  - Device round, 2026-12-23 (first real run, v0.8.9, build 261222.192749): switch on sent the one waiting report, feedback from History arrived, `pull`, `ReportReplay` the same on all 19 checks.
  - Still to do: a few more runs (one report each), then switch off (server prefix gone; last, since it deletes the reports).
- [ ] DR11. **Trace of every step in the report** (Dirk, 2026-12-22; with the rules refactor, if the saved-state architecture is chosen). Reports keep everything they hold now (complete plan before / offered / after (DR9), 4 weeks of full runs, check-ins, chat, notes), plus:
  - the saved plan state in every snapshot: unlike today's fold, it can't be rebuilt from history;
  - proposer (basic rules or coach), which rule fired, and the facts it got;
  - the basic rules' own answer, always, also when the coach proposed (coach vs rules on every check-in);
  - coach: raw proposal, model, prompt version;
  - hard limits: each check, pass or fail, and whether it fell back to the rules' session;
  - watch: which entry of its table it used (e.g. "after 12 days"), reported with the run.
  New fields optional (`DiagnosticReport` schema rule in CLAUDE.md); `ReportReplay` checks each step.
- [ ] DR12. **Server can encrypt reports, not decrypt them** (Dirk, 2026-12-23; TDD; before external testers *(proposed)*, LAUNCH B1). Why: today the `api` function holds both `REPORTS_KEY` and the bucket login, so a hacked server exposes the whole archive of health data. Afterwards it exposes only what arrives during the hack. Encrypting on the phone would cover that too, but was dropped: the coach proxy (PX) sees chats in the clear anyway. No app change.
  - **Technique:** HPKE with the hybrid ML-KEM-768 + X25519, HKDF-SHA256, AES-256-GCM: `cryptography.hazmat.primitives.hpke` in the 51.0.1 we already ship (`KEM.MLKEM768_X25519`). Not plain X25519: stored reports would become quantum-vulnerable. Tried 2026-12-23 on the Mac: round trip works, a wrong object name (as `info`) is refused, ~1.1 KB extra per report. Not yet tried on Scaleway.
  - **Key pair:** a script makes it on the laptop. Private key in the password manager and a local file outside `server/deploy/*.env` and the repo, so a deploy can't upload it. Lose it and the reports are gone. The server gets only the public key.
  - **Server** (`reports/crypto.py`): new format `RSR2` + key id + HPKE output, object name still bound. The key id makes later key changes possible (SECURITY.md S3).
  - **`scripts/reports pull`:** decrypts `RSR2` with the private key, still reads `RSR1` with the old key.
  - **Existing reports:** deploy first, then re-encrypt the `RSR1` objects from the laptop (rewriting probably restarts their 180 days, check; few are left after DR8's switch-off), then remove `REPORTS_KEY` from the functions and the env files. Check in the Scaleway console that it's gone: until then the old reports aren't protected.
  - **Docs:** SECURITY.md (C1, S3, key table, section 5), `server/deploy/README.md`, `env.example`, "Server storage" above.

## Phase RF: simpler rules, one place that decides (before Phase CI)

Goal: a small, explainable rule set on the phone, a watch without rules, and one slot where the coach can later propose instead of the rules. Interview with Dirk 2026-12-22. The Active decisions above describe the code as it is now; the steps below replace the ones they name.

```
check-in → proposer (basic rules, or the coach) → hard limits (CI4, coach only) → card → tap → saved plan state → watch
```

### Decisions (Dirk, 2026-12-22; *(proposed)* = filled in by Claude, not confirmed one by one)

- **Saved plan state** instead of replaying the whole history (the fold): the plan as data (`TrainingPlan`), the position in it, the counts and the runner's choices; one step per check-in. Why: the fold reads the fixed 10-week table and guesses choices from what was run (H13), so it can't follow a plan the coach changed. Cost: later rule changes don't correct past progress.
- **Free rules, in this order**, for plan runs and own runs alike, measured on running minutes and longest run (extra rounds count; warm-up, walks, cool-down and exercise don't) against the session the plan had:
  1. Complaints (table below) and gaps come first. Tough or uncomfortable = repeat (a test is done however it felt).
  2. **Done:** at least 90 % of both, in week 1 87.5 % (7 of 8 minutes) → move on. The test too, unless the watch saw a pause and the runner doesn't confirm; the goal run only when run whole (Dirk, 2026-12-23: "you ran 30 minutes" must be 30). Strong (rule 4) always counts as done. An Easy that was cut short or tough comes again, not optional.
  3. **A week back:** under two thirds of both, twice in a row → offer last week's Settle; week 1 just repeats. Tests too (under 10 of 15 min, 20 of 30). The reason for stopping doesn't matter.
  4. **Skip ahead:** as much as next week's Stretch (100 % of both), twice in a row → offer the session after it: week 1 → week 3 Settle, 2 → 4, 3 → 5, 4 → 6, 5 → week 6 **test** (milestone and benchmark), 6 → 8, 7 → 9, 8 → week 10 Stretch, 9 → goal run. Each run is compared with the week after its own session. Counts only when comfortable, not Tough, complaints 2 or less and rested (44 h); not with an open injury note; it stays within CI4's Middle limits in all nine weeks, so it needs no check of its own (a test in RF3 guards that). **One strong Stretch** goes straight to next week's Settle, without the Easy and without a card.
  5. **Anything else:** repeat (after a Stretch: an optional Easy, then the Stretch again). A good run after too little rest (44 h) too.
- **Own runs** (Dirk, 2026-12-23): a good one counts like a plan run; one that isn't done changes nothing (no repeat, no count toward a week back). Complaints count on every run.
- **Complaints** (Dirk, 2026-12-23; replaces T6's table): on a Settle, Stretch, test or own run 3 = this week's Settle, 4 = the Easy of a week earlier, 5–6 = of two weeks earlier, 7+ = week 1. On an Easy: 3–4 the same Easy, 5–6 a week earlier, 7+ week 1. Never optional. Week 10 has no Settle: a 3 on its Stretch gives week 9's Stretch, on the goal run week 10's Stretch.
- **Injury note** (Dirk, 2026-12-23; replaces T17's 3 good runs): opened by a score of 4+ (a 3 no longer opens one) or the runner's words. While open: a 1 closes it at once and the plan goes on, a 2 repeats once, and the second run in a row of 2 or less closes it. A note from a 4+ closes the same way. This is Middle and the free tier; slider steps 1 and 2 close later (CI4's table).
- **Injury notes still expire** after 3 weeks without a mention (Dirk, 2026-12-23), as today.
- **Counts** *(proposed)*: a run that isn't under two thirds of both resets "back"; one that doesn't count as strong (also: strong but tough, Dirk) resets "ahead". Easies neither add nor reset. Complaint and gap step-backs and either choice on the card reset. Keep mine on "a week back" = repeat.
- **Accepted:** someone who always stops early after full-length runs keeps repeating; the coach may spot it.
- **Out of the free tier, to the coach:** early step-up, long walks (structural walking), half step. Skip ahead replaces the early step-up and T14's 2-of-3 catch-up with its limit of one week.
- **No check-in, no move:** phone and watch keep offering the same run until the check-in, however late; Today says "Check in to move on". Only gaps change it. Replaces "counts as good after 3 days" and the watch's own fold (T4).
- **Late check-in on an older run** (Dirk, 2026-12-23), when a newer run is already checked in: saved only. It doesn't move the plan or its counts, and doesn't touch an open injury note. A new injury note from it is saved for reference but already closed. Why: if it wasn't mentioned at the newer run, it's probably not serious.
- **Gaps:** 6 days repeats the previous session (an unchecked run: that run again) *(proposed)*; from 12 days one week back per 12 days, down to week 1.
- **After 3 months**, opening the phone shows "Nice to see you back after such a long time!" with the stepped-back schedule or a new "Find my level" run. The watch alone uses the stepped-back schedule.
- **Find my level** (LAUNCH N3): in onboarding and after 3 months only; no "Continue from here" button (too easy to go too hard).
- **Watch:** no rules. It gets the next session, the Easy's end date with what follows, and a table "after n days: this session". Without a new plan it stays on the session it last ran, so a stepped-back session isn't undone.

### Steps

Order (Dirk, 2026-12-23): CI10 (golden set, done), then RF1 to RF8. CI4 moved whole to Phase CI, just before CI5: skip ahead never reaches its limits, so nothing in this phase needs it. CI10's scenarios are whole journeys (runs, check-ins, taps, dates → expected session after each), since old code takes a history and new code a state. Each step below: `swift test` with the golden set, and only the differences named here. In `golden-set.json` those are the `today` values (48 of 86 scenarios); a step that changes the rules makes them disappear, and after RF4 none are left. Change scenarios in `docs/golden-set/scenarios.py`, then run `python3 docs/golden-set/check.py`.

- [ ] RF1. **Remove what goes to the coach** from the fold: early step-up, structural walking, half step, their offers, cards, demo arguments and prompt lines. Keep the facts they used (`RunAnalysis`, `position(of:)`) for CI1. Old stored decisions must still decode.
- [ ] RF2. **Saved plan state** (TDD, RunSteadyKit): `PlanState` and one step function (state + run + check-in + now → proposal with the rule that fired and its facts; then state + choice → new state). Phone stores it; Today and the check-in read it. The state holds the session to run *and* the plan session it stands in for *(proposed)*: the same for the free rules, different for a coach variant (CI5). Migration: run the old fold once for the first state, then remove the fold.
- [ ] RF3. **The free rules** (TDD): done / back / ahead / repeat as above, own runs included. Fixes that walking early in every run counts as completed today (`completedPlannedRounds` only counts rounds). Includes the new complaint table, the injury note's closing rule (`CoachNotes`, `Store.noteComplaint`) and the texts that go with them (test question: 90 % is enough). Claude drafts the texts here and in RF4 (cards, "Check in to move on", 3-month card, test question), Dirk edits them. The late check-in on an older run has no golden set scenario yet: propose one to Dirk first. One test that skip ahead stays within CI4's Middle limits in all nine weeks (longest run +50 % under 10 min, +33.5 % from 10; weekly minutes +45 %; 45 min per session), counted as CI4 says.
- [ ] RF4. **Gaps and no check-in** (TDD): one week per 12 days, unchecked runs wait, "Check in to move on" on Today, the 3-month card (its "Find my level" button comes with N3).
- [ ] RF5. **Watch without rules:** the table instead of `GapRule.adjust` and `ownSuggestion`; drop `WatchPlanSource`, `Decision.wire` and "picked on the watch". Bump `SyncProtocol.current` and `minimumWatch`.
- [ ] RF6. **DR11** (trace in the reports), with RF2 and RF5.
- [ ] RF7. **Docs:** Active decisions, PLAN.md, CLAUDE.md (rules, launch arguments), site/faq.md, docs/runner-rules.md ("the watch applies them on its own" no longer holds), LAUNCH C5, N3, N5.
- [ ] RF8. **Verify:** `swift test`, both `xcodebuild test` schemes, a device run with a late check-in and a gap. Add scenarios from real reports to the golden set, without ids, dates or personal details (left from CI10).

## Phase PX: coach proxy (after RF, before CI; LAUNCH C1, A3, P4)

Goal: the coach runs through our own server, so the Claude key leaves the app, model, effort and instructions change without an app build, and every call's cost is known. Interview with Dirk 2026-12-22. Order overall: DA1–DA3 now → RF → PX → DA4–DA10 → CI11 → the rest of CI.

```
app: facts (Swift) + chat → POST /coach (coach id, purpose, check-in id) → limits → instructions + facts → model → reply + version
                                                                                      └→ coach_calls row (tokens, cost; never text)
```

### Decisions (Dirk, 2026-12-22; *(proposed)* = filled in by Claude, not confirmed one by one)

- **Minimal but safe now:** key only on the server, model and effort per purpose, call log, limits, off switch. Later: App Attest (A1) before external TestFlight, the subscription check (A2) at the paid launch (testers don't pay), the EU model (C3). Limits stay in every stage: App Attest stops neither a real runner overdoing it nor a public TestFlight link.
- **Separate coach id** next to the push install id, which stays as it is. Why: the push id only exists once APNs hands out a token (no notifications = no id), and on a 401 at `/register` the app silently makes a new one. The coach id has its own secret, is made at first launch, registers without a device token and is never replaced silently. Kept per device *(proposed)*: a new phone gets a new id.
- **Allowlist** of coach ids on the server; everyone else gets the check-in without AI, not an error. Kept apart from the install rows, whose 90-day purge must not lock out a tester. Once App Attest is in: only on dev, for Simulator and headless tests.
- **Split prompt:** instructions, model and effort on the server; the app sends the facts as a text block, plus the chat. Why: tuning takes a deploy, not a build, and reaches older builds too; the facts stay in Swift next to the rules. Only a new kind of fact needs an app build.
- **One version number** covers instructions + model + effort of all purposes *(proposed)*: any change to one of them is a new version. The server returns it; reports and the call log store it.
- **Chat order per message:** extract the note → the app applies it and runs the rules → Steady replies with the updated facts. Two requests, since the rules run on the phone. If extraction fails or takes too long, Steady replies anyway. (Today both start at once, so Steady can answer from the old plan; the wrap-up already extracts first.)
- **One check-in without AI** for the free tier, ids not on the list, and AI unavailable (offline, provider down, limit, off switch). No free text, because nothing reads it: buttons instead. Fits the rule that only taps or code change the plan.
- **Privacy:** never both ids in one request, row or log line (as with the reporter id, Phase DR). Never chat or prompt text in the database or logs. "Delete my data" covers both ids.

### Facts from the code (2026-12-22)

- Calls per check-in: only taps = 1 (wrap-up); each typed answer +1 (extraction); each chat message +2 (extraction + reply).
- `require_install` counts 60 requests/hour per install, shared with run uploads: the coach needs its own limits, or a long chat could get a run upload refused.
- `Coach.swift` drops the `usage` block of every reply and sends no `cache_control` (no prompt caching).
- `systemPrompt` mixes instructions and facts; a few instructions depend on facts (`editorRule`, early step-up, half step, easier run). RF1 removes some of them first.
- Every authenticated call opens the database: ~€0.01 per wake-up (K0f's price, ≥ 5 min), possibly as much as a whole check-in on Haiku.

### Steps

- [ ] PX1. **Coach id on the phone:** id + secret in the Keychain (`ThisDeviceOnly`), made at first launch. Diagnostics screen: the full id with Copy, and "Coach allowed: yes / no / can't reach the server"; never the secret. A refused id is shown there, not replaced. Fixed test credentials (id + secret) for Simulator and headless runs from a gitignored config, since erasing a Simulator makes a new id.
- [ ] PX2. **Coach login and allowlist** (server, TDD): tables for coach installs (secret hash only) and the allowlist; `server/scripts/coach-allow add|remove|list [--env]` with a note per id (who). Not on the list → 403 with a reason the app understands.
- [ ] PX3. **Call log and prices** (server, TDD): table `coach_calls`: time, coach id, check-in id (random, made by the app per check-in, not the session id: reports use that), purpose (`wrap-up`, `reply`, `extract`), version, model, effort, app version (DA2), input / cache write / cache read / output tokens, cost in USD, duration, outcome. Failed calls too. Kept 90 days (purge in the daily CRON pass). Prices per model in one table in the repo, including Haiku 5.5's higher price above 100k input tokens; a configured model without a price fails the tests.
- [ ] PX4. **Limits and off switch** (server, TDD), checked before each call from `coach_calls`: **$1 a day for everyone together**; per coach id a daily number of calls *(proposed: 60, about 25 chat messages)*; maximum message length and messages per check-in. Off switch and amounts changeable without a deploy *(proposed: a settings row, changed by script)*. Log line when a limit is hit. Backstop: a monthly spend limit in the Claude Console *(verify it can be set per workspace)*.
- [ ] PX5. **`POST /coach`** (server, TDD): validates the request, puts the instructions for its purpose before the facts (same start every time, so prompt caching can work), calls the model, writes the log row, returns text (or the extraction JSON) + version + model. Behind a small provider interface, so C3 can swap it. Model timeout below the function's 90 s. Key as a secret env variable, one key for the proxy only.
- [ ] PX6. **`GET /coach/status`:** available or not, and why. The app calls it when the check-in opens: it then knows whether to show text fields, and function and database wake up while the runner taps through the questions (cold start ~20 s, then the database).
- [ ] PX7. **The app uses the proxy:** move the instructions to the server, keep the facts block in Swift; the new chat order, extraction waits at most 10 s *(proposed)*. Reports take version and model from the response instead of `CoachPrompt.version` (old reports must still decode). Remove the direct call and `Secrets.plist` from the app and the docs; then Dirk revokes the old key.
- [ ] PX8. **Check-in without AI** (LAUNCH P4): no chat field after the wrap-up and no "Or type your answer" at the questions. After the wrap-up: **"Something hurts"** reopens the complaint slider; **"It's over"** (only with an open injury note) asks "Close the note?". `ScriptedCoach` no longer claims "I've added that to today's notes". AI unavailable: one line, e.g. "Steady can't chat right now. Your check-in is saved and your plan works as usual."; failing mid-chat keeps the message with "Try again". Free tier: explain why there's no text field (wording and place: ask Dirk). Demo argument and UI test walkthrough.
- [ ] PX9. **Several runners at once:** `api` runs at most one instance; check whether it handles one request at a time (unverified). If so, one slow reply holds up everyone, run uploads included: raise `max-scale` or give the coach its own function.
- [ ] PX10. **Verify and docs:** `uv run pytest`, `swift test`, both `xcodebuild test` schemes. Device round: typed answers, a chat, a new injury note that changes the card, off switch, limit reached, airplane mode, an id not on the list. Compare a day of `coach_calls` with the Claude Console's cost page. Docs: CLAUDE.md, server/README.md, server/deploy/README.md, tester steps (copy the coach id, mail it, again after a new phone), LAUNCH L1/L6.

## Phase DA: dashboard for costs and usage (DA1–DA3 now, the rest after PX)

Goal: see what the coach and the server really cost, per hour or day, per runner and per version, before CI makes the coach smarter. Interview with Dirk 2026-12-22. Design: [dashboard/prototype.html](dashboard/prototype.html) (mock data; open it in a browser), approved by Dirk 2026-12-22. Replaces K0g and K0h (archive).

### Decisions (Dirk, 2026-12-22; *(proposed)* = filled in by Claude, not confirmed one by one)

- **Local:** Python (`uv`) + SQLite + one plain HTML page in `dashboard/`, served on localhost only. Database file and keys stay out of git. No Grafana, no hosting.
- **Collector on the laptop:** hourly `launchd` job that catches up after sleep. Only running totals (Scaleway cost, TestFlight) need a snapshot at the right moment; everything with its own timestamps can be fetched late and still gives hourly detail.
- **Steering numbers:** AI cost per runner per month (cost per check-in × 13), target at most **€1** (a placeholder until the price is set, LAUNCH A4), and cost per check-in per version.
- **Versions are compared on the evals' fixed chats** (CI11), not on real check-ins: a chatty runner makes a version look dearer. Real check-ins are shown next to it.
- **Costs chart:** stacked bars (coach for runners, coach for evals, database, other Scaleway; euros left, grey lines) with the runs as a blue line behind them (own axis right, no lines). Usage charts as blue lines; today's unfinished stretch dotted.
- **Filters** for app version and prompt version, both "All" by default, each option with its share of the runs. They filter costs, usage and the AI cost tiles; the chosen version is highlighted in light blue in the tables and the score/cost chart.
- **Forecast:** spent so far + last week's check-ins per day × the cost of the chosen versions.
- **Currency:** store the original amount, show euros at the day's rate.

### Facts (2026-12-22)

- **Scaleway FinOps API** (`billing/v2beta1/charges`, CLI `billing charge list`) works with the profile `runsteady-dashboard` (`BillingReadOnly` + `ProjectReadOnly`): `scw -p runsteady-dashboard billing charge list start-date-after=… end-date-before=… clamp-to-time-range=true page-size=100 -o json`. Database CPU (€3.48 so far in December, ~98% of the bill) and Functions are **one charge for the whole month**: asking for one day returns the month total ÷ 31 (€0.112248 for four different days). Never graph clamped values. It's refreshed now and then, not per request: `updated_at` stands still in between. Seen 2026-12-22: 23 to 81 min apart, so hourly collecting is enough. `updated_at` is when Scaleway counted, not up to when usage is included: the CPU of a deploy at about 21:32 CET (~€0.014) was missing from the count at 21:52 and there in the one at 22:43, so 20–70 min late. Probably booked per whole clock hour: database storage steps fit that, but it's one CPU jump, not proven. Functions totals move in fixed steps and sometimes drop slightly (rounding, it seems): no use for timing. A month without charges answers with the current month's, clamped to €0.
- **Claude Usage and Cost Analytics API** (beta): cost and tokens per minute, hour or day, per API key and model, 365 days back; data usually within 4 h, at most 24 h. Needs an Admin key, so an organization: Dirk's account is still an individual one ([docs](https://platform.claude.com/docs/en/manage-claude/usage-cost-analytics-api)).
- **Cockpit:** Prometheus and Loki query endpoints with a query token; metrics 31 days, logs 7 days. Has database CPU, requests, status codes; no function duration metric in the docs.
- **TestFlight:** [`betaBuildUsages`](https://developer.apple.com/documentation/appstoreconnectapi/get-v1-builds-_id_-metrics-betabuildusages) per build: installs, sessions, crashes, invites, feedback. Apple's example shows one total over a period, so daily numbers come from our own snapshots.
- **App Store:** [analytics reports](https://developer.apple.com/help/app-store-connect-analytics/overview/analytics-reports-api/) and sales reports, daily; complete after two days, some rows with fewer than five users left out, and collection starts when first requested.
- The server deletes runs 24 h after they end; the usage history is `usage_counts` (DA3, `server/src/runsteady_server/usage.py`), on dev since 2026-12-22. Requests from builds before DA2 count as version `unknown`.

### Steps

DA1–DA3 are done (archive). After PX:

- [ ] DA4. **The real page:** the prototype on real data from SQLite, starting with DA1 (`scaleway.costs`: cost per interval between two counts by Scaleway). Database CPU shows up 20–70 min late (measured once, see Facts), so `costs` can put it about an hour too late, more if the laptop slept, and a late-evening run can land on the next day: show it per day, or correct for the delay. Shows per source when it was last synced. No source yet = an empty section, never mock numbers.
- [ ] DA5. **Coach log and usage counts:** fetch `coach_calls` (PX3) and DA3's counts once a day, plus a Refresh button (~€0.01 per database wake-up, so not hourly). Own read-only database key. Rows are kept for good on the laptop. Fills cost per check-in, calls per check-in, split by purpose, version table, usage charts and filters.
  - **What can't be split:** a push or a run has no prompt version. With a prompt filter on, count check-ins (from `coach_calls`) and grey out runs and pushes; the prototype still filters them all. Check-ins without AI never reach the server, so "check-ins" means check-ins with AI.
  - Database cost per version is an estimate, by share of the requests; other Scaleway costs are left out under a filter. The page says so.
- [ ] DA6. **Cockpit** (from K0g): Dirk makes a token with only the metrics and logs *query* scopes. First check which metric names exist. Database CPU fills the hours the laptop slept, marked as an estimate. Also `server/scripts/logs`: the last n hours, filtered on function or text, so "did the push go out?" is one command.
- [ ] DA7. **Claude's bill:** Dirk converts the account to an organization (undocumented what that costs or changes: read the confirmation screen first; not the claude.ai Team plan) and makes an Admin key with an expiry date. It can manage the whole organization, so: laptop Keychain only, never on the server. Compare the bill per key (proxy, evals) with our own log; warn above 5% *(proposed)*. Without it the dashboard works; compare by hand once a month.
- [ ] DA8. **TestFlight** (once there's a first build): App Store Connect API key, a daily snapshot per build, plus upload date and expiry. Warn 14 days before a build expires *(proposed)*.
- [ ] DA9. **Mac notifications:** cost per runner above the target, the daily cap reached, a source not synced for a day.
- [ ] DA10. **Verify and docs:** a week of real data; the month total against the Scaleway console; laptop closed for a day → no lost cost, gap marked. CLAUDE.md (structure, commands), `dashboard/README.md`. Give K0f the measured database cost per runner.
- [ ] DA11. **Installs and revenue** (after the App Store launch): request the ongoing analytics reports on day one, since history starts there; sales and subscriptions per day.

## Phase CI: coach insight on the new plan

Goal: the paid AI coach uses what the plans teach (tips, complaint score, volume before continuity) and makes finer proposals from the last weeks' progress, the runner's reports and the coach style slider (cautious ↔ adventurous), which may also set the plan's length. Free tier: the 10-week plan of Phase T, unchanged. Builds on Phase T, LAUNCH C2 (evals), C5 (AI steering) and Phase S ST6 / LAUNCH N5 (slider). Any step that changes a runner's plan (CI5, CI6, CI8) also makes `AppModel.trainingPlan` return that plan, goal and active rules included, so diagnostics reports show it before and after (DR9). Rule: the AI proposes, code checks against hard limits and falls back to the rule's session; nothing changes the plan from the model's reading of free text, only taps or code (Active decisions). From PX on, instructions (CI2's tips too), model and effort live on the server and the facts (CI1) in the app; each change is a new version, checked with CI11 for score and cost.

### Steps

- [ ] CI11. **Eval runner** (first step of CI after PX and DA; the first version of LAUNCH C2, CI7 adds scenarios): a fixed set of check-ins and chats (facts + what the runner says), run on the Mac with the proxy's own code, so the same instructions, settings and prices, never through the live proxy. Own Claude key, so evals can't use up the daily cap or lock out a tester. Per version: score (part checked in code, part by a model), cost per check-in, wait time. Results go to the dashboard's SQLite as "eval": that's its version table and score/cost chart. Every change to instructions, model or effort runs here before it goes live.
- [ ] CI1. **Progress facts for the coach** (code, TDD): per recent week: sessions run, Easy taken or skipped, Stretch outcome, repeats and step-backs, complaint scores and effort (trend), hours between runs (J4), extended or shortened runs and walks. One compact block in the prompt; the model never computes them.
- [ ] CI2. **Tips from the beginner plans:** [docs/coach-tips.md](docs/coach-tips.md) as a compact prompt section (or bundled resource). When the runner reports experiences (heavy legs, out of breath, shins, missed week, wants to run daily, losing motivation), Steady picks a fitting tip and words it in its own voice; never diagnoses, names no brands or shops. Keep the file the single source; refresh it when sources change.
- [ ] CI3. **Complaint slider from the chat** (same table as T6): when the runner mentions a complaint anywhere in the chat (typed check-in answers, later messages), the model only detects it and the app shows the complaint-score slider card (T6); the runner's tap feeds the rule. A missed detection falls back to the check-in question. Evals: English and Dutch phrasings, mild vs. sharp, jokes and non-complaints.
- [ ] CI4. **Hard limits** in RunSteadyKit (TDD; interview 2026-12-22). One validator for every coach proposal, with the rules' session as fallback. Comes just before CI5, the first step where the coach proposes; no longer needed for RF3 (Dirk, 2026-12-23). The plan's own next session always passes: the plan itself goes past the growth limits below (week 1 Stretch 1 → 2 min, week 5 Stretch 6 → 10, week 6 test 10 → 15). Scenarios 78–86 of the golden set become its tests.
  - **Measured against** (Dirk, 2026-12-23): the longest run and the busiest 7 days of the last 14 days. The week with the proposal in it has as many runs as that busiest week (two runs a week: the last run + the proposal), whatever day the next run is on. Why: after 28 and 28 minutes, 28 again is no ramp; counting three runs against two said +50 % (Dirk). Skip ahead then passes in all nine weeks, with or without the Easies (at most +33 %).
  - **Fixed, at every slider setting:** a complaint of 7+ = week 1, no step up with an open injury note, the step-back after a gap. Complaints of 3–6 and closing an injury note follow the slider (three rows below): never milder than Phase RF's complaint table (= Middle), stricter at steps 1–3 (Dirk, 2026-12-23).
  - **Set by the coach style slider:** 7 steps (Dirk, 2026-12-22), the only list of what it changes. Free tier = step 4. Steps 1, 4 and 7 are decided unless marked; steps 2, 3, 5 and 6 are filled in between *(proposed)*, except skip ahead at 6, plan length at 3 and 5, the test week at 5, and the three complaint and injury note rows (Dirk). Estimates, not medical evidence: check in the beta.

    | | 1 Cautious | 2 | 3 | 4 Middle | 5 | 6 | 7 Yolo |
    |---|---|---|---|---|---|---|---|
    | Longest run, under 10 min | +25 % | +35 % | +40 % | +50 % | +60 % | +65 % | +75 % |
    | Longest run, from 10 min | +20 % | +25 % | +30 % | +33.5 % | +40 % | +45 % | +50 % |
    | Running minutes per week | +25 % | +30 % | +40 % | +45 % | +50 % | +55 % | +60 % |
    | Maximum running per session | 35 min | 35 min | 40 min | 45 min | 50 min | 60 min | none |
    | Skip ahead after (strong runs) | 3 | 3 | 2 | 2 | 2 | 1 | 1 |
    | Weeks back after a complaint of 3 / 4 / 5 / 6 (Settle, Stretch, test, own run) | 1 / 3 / week 1 / week 1 | 1 / 2 / 4 / week 1 | 0 / 2 / 3 / 4 | 0 / 1 / 2 / 2 | 0 / 1 / 2 / 2 | 0 / 1 / 2 / 2 | 0 / 1 / 2 / 2 |
    | The same after an Easy | 1 / 2 / week 1 / week 1 | 0 / 2 / 3 / week 1 | 0 / 1 / 2 / 3 | 0 / 0 / 1 / 1 | 0 / 0 / 1 / 1 | 0 / 0 / 1 / 1 | 0 / 0 / 1 / 1 |
    | Open injury note: a score of 1 / 2 closes it from good run | 2nd / 3rd | 1st / 2nd; 2nd / 3rd if a Stretch is next | 1st / 2nd | 1st / 2nd | 1st / 2nd | 1st / 2nd | 1st / 2nd |
    | Rest before a run counts toward a step up | 48 h | 48 h | 48 h | 48 h | 48 h | 48 h | 24 h *(proposed)* |
    | Knobs the coach may turn per check-in (next session) | 3 | 4 | 5 | 6 | 8 | 10 | all |
    | Variety for a steady runner (CI5) | never | never | never | never | every 6th run | every 5th run | every 3rd or 4th run |
    | Size of that variety (CI5) | – | – | – | – | light | light or medium | light or medium, sometimes big |
    | Plan length in weeks (CI6, about) | 14 | 12 | 10 | 10 | 10 | 9 | 8 |
    | Test in week (CI6) | 7 | 7 | 6 | 6 | 6 | 5 | 5 |

    Weeks back: 0 = this week's Settle (after an Easy: the same Easy), 1 or more = the Easy of that many weeks earlier, never before week 1. A 4 may jump further back than a 3 (steps 1–3): it also opens a note (Dirk, 2026-12-23).

    Closing the note (Dirk, 2026-12-23): good run = a score of 1 or 2, counted in a row; a 3 or more starts over. So at step 1, 1-1 and 2-1 close it after two runs, 1-2 and 2-2 need a third. "Stretch" at step 2 includes the test and the goal run. For every note, from a 4+ or from the runner's own words: one rule, at most one extra run; it matters most for own words, which don't send the runner back.

    Steps 1–3 need their own golden set scenarios (propose them to Dirk first).

    Rest has the usual 4 h grace. 48 h is a rule of thumb for runners over 40; younger runners, or those who feel younger, can take less, so only Yolo lowers it (Dirk).
  - **Yolo** *(proposed)*: confirmed once ("raises the injury risk", with an extra line on rest from age 40); at steps 5–7 an open injury note switches to Middle's limits until it closes.
- [ ] CI5. **Finer AI proposals** (C5 on the new plan): from CI1's facts and the slider, the coach may propose a variant within the limits: an extra Settle, a half step, a longer or shorter walk, more volume before a longer run, skipping or keeping the Easy, a quick climb back from week 1 after a 7+ score while runs stay complaint-free, and when to test (week 5 adventurous, week 7 cautious, or an extra 20-min test). Uses the test results (passed easily, out of breath, not yet) and benchmark distances. Offered on a card (Use this / Keep mine), never applied automatically. Compare C5's options A (pick profiles/parameters) and B (write sessions) in the C2 harness. **Decided 2026-12-22:** neither A nor B: the coach turns knobs (CI8's blocks plus run length, walk length, rounds, half step, extra Settle) and picks their values; code builds the session and checks CI4. It never writes a session from scratch. For the next session it may propose on its own, up to CI4's number of knobs per check-in; lasting changes only when the runner asks. **No change is the default:** the coach first looks at the runner's progress (CI1's facts) and what they said, and only then decides whether the plan needs changing at all; if so, with as few knobs as it needs. **The card shows the proposed schedule and the coach's motivation**, never a list of knobs (those go in the DR11 trace). **Variety** for a steady runner is described below. **Judging a variant** *(proposed)*: RF3 compares the run with the session the runner accepted, not the plan session it replaced (a 20-min test instead of week 8's Stretch is only 67 % of its minutes, so it would count as "repeat"). Code marks each variant as standing in for the plan session (done = move on) or as extra (extra Settle, half step: the plan session still comes). Only a variant whose longest run is at least the plan session's can stand in for a Stretch, else it's extra: week 5's Stretch as 4 × 7 has the same minutes, but would send the runner to the 15-min test without the 10-min run. An extra test only replaces a Stretch, never an Easy or a Settle, so the week gets no extra hard run. Evals (CI7): a steady runner with nothing to report gets the plan's own session on Cautious and Middle; on slider steps 5–7 too when code says no variety; when code says yes, a variation of at most that size; every change names a reason from the facts or the runner's words, or says it's for variety. How often variety comes is tested in code (`swift test`), not in the evals. Also takes over the rules RF1 removes (early step-up, long walks, half step).
  **Variety** (Dirk, 2026-12-22): a change for its own sake, when nothing else needs changing. Code decides whether and how big, before the coach is asked; the coach picks what, from that size's list, and explains it.

  - **How often and how big:** CI4's table. Yolo's 3rd or 4th run (25–33 %): not in the first two after a variety, a coin flip on the third, always on the fourth.
  - **Sizes:** light = exercise block, other run order, opening run; medium = another rhythm with the same running minutes (e.g. a pyramid); big = an extra test, only in place of a Stretch, at most once per 4 weeks *(proposed)*.
  - **Real reasons first:** no variety with complaints, an open injury note or another reason to change the plan; it then waits for the next suitable run. Always within CI4.
  - **Counting:** in the saved plan state (RF2), coin flip included, so reopening a check-in doesn't flip again. Offers count: Use this and Keep mine both restart the wait; the choice is recorded too (DR11).
- [ ] CI6. **Slider sets the plan length** (with ST6 / N5, paid only): generated in code from the 10-week base, validated by CI4. Length and test week per step: CI4's table. Cautious side: longer (planned consolidation weeks, as De Hardloopwinkel repeats weeks 3–4 and 7–9). Middle: 10 (the free plan). Yolo side: shorter (steps merged, never past the limits). The Easy window stays 3 days at every step *(proposed)*. Changing the slider mid-plan maps the runner to the matching week (by `position(of:)`).
- [ ] CI8. **Runner's rules as building blocks** (paid; code TDD in RunSteadyKit). The runner asks for a lasting change in their own words; the model only translates it into structured building blocks, code applies them after the rules pick the session (`position(of:)` judges the session before the change), CI4 checks the result and falls back to the plan's own session. A tap applies a rule ("Use from now on / Just this time"), the Plan tab lists active rules with Remove, rules sync to the watch like ST4 settings. Each rule has a scope, a lifetime and an apply order. Chosen over a fixed list of known rules (too narrow) and the model writing sessions (C5 option B: limits only, phone and watch can't recompute it). Catalogue, with what each block does, what's for later and what's left out: [docs/runner-rules.md](docs/runner-rules.md). First set: opening run, run order, Easy required, minimum walk, tests off, hold, two runs a week, time budget, goal from a distance; the rest of the catalogue after that; "Later" waits for a fast-run block type. Requests no block covers → "preference" note. **Since Phase RF:** the phone applies the blocks and sends finished sessions (gap table included), so the rules themselves don't sync to the watch.
  Evals in CI7 (each example, combinations, a request that conflicts with a hard limit, one nothing covers).
- [ ] CI9. **Other complaints and "it's over" from the chat** (after T17, with CI3): a complaint in the check-in about something other than the open injury note (or a second open injury note not mentioned) gets its own slider question; an AI "it's over" for an injury note shows a card in the chat ("Sounds like it's gone: close the note?") instead of counting as nothing.
- [ ] CI7. **Evals and verify:** C2 scenarios for CI2–CI6 (sore + adventurous, always doing more, skipping every Easy, complaint 3 twice, long gap at week 9); `swift test`, both schemes; a device round over a few weeks with the coach on.

## Phase K: check-in push (LAUNCH K1–K5)

Goal: the phone announces the check-in (with sound) as soon as the watch is back in reach, locked or not, and reminds once if it's forgotten. Background in [LAUNCH.md](LAUNCH.md) K1–K5 and H12 above. Server code in [server/](server/README.md).

Decisions: see Active decisions above (Check-in push); full interview notes in the archive.

### Steps

- [ ] K0e. **Check the bill** on 2026-12-15 and later: "Serverless SQL Database – CPU consumption" should stop growing by ~€2.80/day. Cockpit: `cron` lines only when a marker was due and at 03:00 UTC; `marker … error=` or `markers=list failed` means a permission or preferred-project problem. **2026-12-22:** €3.48 database CPU so far in December, against well over €20 at the old rate, so the due markers seem to work. Still open: the Cockpit log check.
- [ ] K0f. **Database choice for prod: compare Managed PostgreSQL DB-DEV-S with Serverless SQL** (before K3f). Estimate 2026-12-14 (Scaleway pricing pages, Paris): Serverless SQL €0.13752/vCPU/h, at least 5 min per wake, 1 vCPU assumed → with due markers ~€1/month at 1 user, ~€6 at 10, ~€39 at 100, ~€99 at 1000, ~€100 (always awake) at 2000; assumes 13 runs/user/month, ~2.2 wakes per run, wakes spread evenly over the day. Managed PostgreSQL DB-DEV-S (2 vCPU, 2 GB) €0.0156/h ≈ €11.40/month flat, plus block storage (€0.0993/GB/month; minimum volume unknown, ~€1 guessed). Break-even ~15 users. Functions stay inside the free tier (400k GB-s, 1M requests) up to 2000 users; the bucket ~€0. Check: whether the "Cost Optimized" DB-DEV-S range suits production (SLA, shared vCPU?), its minimum volume, backups, how Functions reach it (no fixed egress IP: public endpoint, TLS + password, or a private network), the IAM/login model vs Serverless SQL's IAM keys, and migration (pg8000 and `migrations/` should work as they are). With a fixed-price database the due markers no longer save money (keep or drop them). Findings 2026-12-14: (1) production fit: the pricing page calls the *dedicated* vCPU range the one for production; DB-DEV-S is in the separate "Cost Optimized" table, so likely dev-grade. Shared vCPU and SLA coverage not confirmed (check https://www.scaleway.com/en/terms/sla/). Product page: 1 node = 1 dedicated VM, daily backups included. Cheapest dedicated: DB-PLAY2-PICO (1 vCPU, 2 GB) €0.0233/h ≈ €17/month → break-even ~20 users. (2) Minimum volume: not in Scaleway's docs; a third-party blueprint (Qovery) says 5 GB (≈ €0.50/month); volumes grow, never shrink; the console's create screen shows the real minimum. (3) Network: Functions can join a Private Network (no extra cost, one per function, egress only), and a managed DB can be attached to one after creation, so no public endpoint needed. Catch: the namespace must be created with VPC support (unknown for `runsteady-dev`; prod gets a new namespace anyway). Public endpoint + TLS + password also works, but can't be IP-limited (no fixed egress IP). Decide with measured numbers from the dashboard (DA10): coach calls wake the database too (PX), so the break-even comes at fewer users than estimated here.
- [ ] K3f. **Prod:** namespace `runsteady-prod`, move `API_HOSTNAME` (api.runsteady.irlabs.nl) from dev to prod (server/deploy/README.md), logs and cost alerts, privacy (K5) noted for L1/L6. **Not now: do it just before the TestFlight beta (LAUNCH B1)**, since TestFlight builds talk to api.runsteady.irlabs.nl; until then dev keeps the hostname and K3g runs against dev. Prepared 2026-12-13: checklist in [server/deploy/README.md](server/deploy/README.md) "Production (K3f)" (Dirk: run the deploys, change the CNAME); K5 noted at L1/L6 in LAUNCH.md. `prod.env` also needs `DB_APP_ACCESS_KEY` (K0d), or the prod CRON runs hourly.
- [ ] K3g. **Device test round** with the full relay: the push while locked, no double notification when the phone is open, reminder once (server or local, never both). Plus the K2d trials still open: back via the phone only (watch Wi-Fi off), and > 5 min out of reach. Steps: [docs/k3-push-relay-test.md](docs/k3-push-relay-test.md). **2026-12-23:** trial 2b passed on a real run (phone side of the log); the rest is open.
- [ ] K3i. **Sign APNs tokens with `cryptography` instead of `ecdsa`** (Dirk, 2026-12-23; TDD; SECURITY.md open point S1). Why: `ecdsa` leaks timing (CVE-2024-23342, no fix planned), which could expose the APNs key; `cryptography` is already in the deploy zip. The catch: it's compiled, so a wrong build stops push too (on 2026-12-22 a glibc build took the whole API down). Hence the two safeguards.
  - **Signing** (`push_relay/apns.py`): ES256 as now, JWS signature as raw r‖s of 64 bytes (`cryptography` returns DER, so convert), deterministic nonce (RFC 6979) if the library offers it. Remove `ecdsa` from `pyproject.toml` and the tests (`test_apns.py`, `test_relay.py`), and the "Pure Python on purpose" docstring.
  - **Safeguard 1, load it only when a push is sent**, as `reports/crypto.py` does: if it can't load, `/register`, `/coach` and the rest keep working, and `/run-ended` still stores the run and its reminder. Test like `test_a_broken_cryptography_leaves_the_other_routes_alone`.
  - **Safeguard 2, `/health` checks that it loads**: 503 if not. `deploy/deploy` must then stop with a clear error: its `curl … && echo` doesn't end the script on a failure today.
  - **Check:** `uv run pytest`; deploy to dev, `/health` 200, one real push arrives (K3g's test); `pip-audit` (SECURITY.md section 7) finds nothing on `ecdsa`. Update SECURITY.md (C3, S1).

## Phase S: settings page

Goal: a Settings screen on the phone for coach tone, default warm-up/cool-down, voice, motivational reminders and usage feedback. The watch gets what it needs with the plan and keeps working without the phone.

### Facts from the code (2026-12-13)

- Warm-up/cool-down are hard-coded at 300 s in the automatic plan (`Progression.swift:36`). Manual schedules set their own in `ScheduleEditorView` (0–15 min, 1-min steps).
- Voice is hard-coded on the watch: Daniel (en-GB) in `RunSteadyWatch/Cues.swift:13`, chosen in the F5 voice lab.
- Coach tone lives in the `Coach.swift` system prompt ("warm and calm"). Model runs at default settings (Coach memory decision).
- No settings store yet: no `@AppStorage`/`UserDefaults` in either app.

### Decisions (2026-12-14)

1. **Coach style** (= LAUNCH N5): 7 steps, Cautious ↔ Yolo, Middle at 4 (Dirk, 2026-12-22; was 5); values in CI4's table. Paid tier only; free tier gets the fixed middle profile; the slider shows greyed out with an upgrade hint (opens the paywall, P2). The level tells the AI how boldly to adjust the next run's schedule, through C5: the AI proposes, RunSteadyKit validates against hard limits (max step-up, pain/gap never step up) and falls back to the rule's session. Matches the CLAUDE.md rule (AI proposes, code checks against hard limits).
2. **Default warm-up/cool-down:** used for every automatic or AI-made plan. Manual schedules keep their own values; the editor isn't prefilled from it.
3. **Voice locales:** check on the Series 5 and 11 which compact English voices exist before choosing the list and the fallback (ST7).
4. **Motivational reminders:** after 3 days without a run, then once more at 7 days. No more after that. Off by default, none while a check-in is pending, a run resets both.
5. **Usage feedback:** *(2026-12-21: transcripts moved to Phase DR's diagnostics reports, offered to everyone; ST9 keeps the counters only, and the paid/AI-consent condition below applies to them alone.)* anonymous counters **and** coach transcripts, sent to the Scaleway `api` function. Fully opt-in, off by default, only offered with the AI coach (paid + AI consent N6). Feeds LAUNCH B3, L1, L2. Opt-out deletes everything stored for that install. What was already learned from it stays: changed rules, prompts and eval scenarios. Rules for that: transcripts never go into the repo or the C2 set as they are, only as rewritten cases with no ids, dates or personal details. Counters are stored only as aggregates. Privacy text (L1) says so: "opting out deletes your data; improvements already made from anonymised data stay" *(verify wording with GDPR, Recital 26)*. Raw data is kept 90 days (purged by `push-cron`, like idle installs).

### Steps

- [ ] ST1. **Settings model** in RunSteadyKit (TDD): `AppSettings` struct, `Codable`, defaults (tone middle, warm-up/cool-down 5 min, voice en-GB, reminders off, feedback off), decoding tolerant to missing keys so older stored values load.
- [ ] ST2. **Phone store:** persist `AppSettings` (UserDefaults/`@AppStorage` or SwiftData, pick one), observable from `AppModel`.
- [ ] ST3. **Settings screen** (`RunSteady/SettingsView.swift`): entry point (gear on Today or a tab in `RunSteadyApp.swift:323`), sections Coach / Run / Voice / Notifications / Privacy. Tone as a discrete slider with labels; minute steppers like the schedule editor; locale picker; two toggles. Footer: app version. Move the hidden diagnostics entry here? (decide). Privacy gets the "Diagnostics reports" switch (moved from the hidden diagnostics screen, same UserDefaults key, Phase DR).
- [ ] ST4. **Sync to watch:** add settings to the application context next to the plan (`Shared/Connectivity.swift`). Watch stores the last received settings, uses defaults without a phone. Bump `SyncProtocol.current` if the payload change is breaking.
- [ ] ST5. **Default warm-up/cool-down** (TDD): `Progression` (and later the C5 AI plan) takes them as input instead of 300; plan re-sent on change. Manual schedules untouched.
- [ ] ST6. **Coach style slider** (needs P1 subscription state and C5): 7-step slider, paid only. Level goes into the coach prompt and the C5 steering request; RunSteadyKit validates with that step's limits from CI4 (TDD: the fixed limits hold at step 7). Free tier: fixed middle profile, slider greyed out with an upgrade hint.
- [ ] ST7. **Voice locale on the watch:** `Cues.voice` from settings with fallback (decision 3); preview button on the phone? (the phone's voices differ from the watch's). Check in watch diagnostics which voices exist.
- [ ] ST8. **Motivational reminders:** rule in RunSteadyKit (TDD, next to `ReminderRule`/gap rule): last run + 3 days and + 7 days, same day window as `ReminderRule`, both rescheduled after every run (and when turned on); local notifications only, request notification permission when turned on (not at launch), texts in `Localizable.strings`, cancel all when turned off.
- [ ] ST9. **Usage feedback (counters only; transcripts: Phase DR):** toggle shown only with the AI coach active. Consent text. Server: route on `api` (install auth, rate limit), tables for counters, 90-day purge in `push-cron` (its daily 03:00 pass; the other ticks only open the database for a due marker, K0d), delete on opt-out. Phone: queue and send. Update B3, L1, L2 in LAUNCH.md.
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
- [ ] D11. **No "Watch app too old" alert** (Dirk, 2026-12-19): drop the pop-up (`TodayView` `tooOldAlert`, `dismissedTooOld`); the status line on Today ("Watch app too old (…) · needs …") stays. Why: after a phone install, iOS pushes the new watch app by itself and the mismatch clears once the watch app runs, so the warning only alarms. Check that nothing else waits on the alert (D8 covers the remaining sync notices).
- [ ] D12. **Session names when the runner wants another rhythm** (Dirk, 2026-12-20): when the runner says in the chat that the Settle / Stretch / Easy order (1-2-3) doesn't suit them, the coach and the UI stop leaning on the role names: hide them, or use more general wording ("an easier run", "this week's step"). Covers the coach prompt (T14 names own runs by position, e.g. "≈ Week 5 · Settle"; T10 names roles), Today's "My schedule ≈ …" title and the check-in card. Open: how the wish is detected (a tap or setting rather than the model's reading of free text, per Active decisions) and whether it is stored as a preference note.
- [ ] D13. **Test questions for an own run like a test** (Dirk, 2026-12-20): since T14 a good own run that covers the week-6 test or the goal run counts as passing it, but the check-in asks the usual questions and no benchmark is kept. When an own run ran like a test (one non-stop run of at least 15 or 30 min, covering that session), ask the test questions (ran the whole time, talk test, complaints) and keep it as the benchmark (`TestResult`, Today's week-6 comparison), as for a planned test.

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
- [x] H12. **Check-in arrives on unlock; say so on the watch.** Done 2026-12-09. Watch summary hint reverted to original text/position 2026-12-15
- [x] H13. **Check-in stepped back unasked:** fold resumes at the run's session. Done 2026-12-09
- [x] H14. **Logs: send only what's new.** Done 2026-12-15
- [x] R3. **Device test round** (Series 5, v0.8.7): H6/H12 (check-in on unlock, sound on), H7, H11 work on device; H9/H10 covered by the UI tests; H5 fresh install left for onboarding; H8 Fitness compare skipped (late 1 km not seen since). Done 2026-12-15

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
- [x] K0g. **Observability** replaced by DA6. 2026-12-22
- [x] K0h. **Costs per day** replaced by DA1. 2026-12-22
- [x] K3h. **Cold calls answered 504:** function timeout 90 s, timing log. Done 2026-12-17

**Phase 1d: mixed sessions and "Taste of next week"**
- [x] M1. **Blocks model**. Done 2026-12-15
- [x] M2. **Engine with blocks**. Done 2026-12-15
- [x] M3. **Analysis per segment**. Done 2026-12-15
- [x] M4. **Level of a mix**. Done 2026-12-15
- [x] M5. **Sync protocol 2**. Done 2026-12-15
- [x] M6. **Phone block editor**. Done 2026-12-15
- [x] M7. **Watch blocks**. Done 2026-12-15
- [x] M8b. **Manual runs at the plan level count**. Done 2026-12-15
- [x] M8a. **Stricter early step-up**. Done 2026-12-15
- [x] M8. **Taste of next week**. Done 2026-12-15
- [x] M9. **Coach and taste requests**. Done 2026-12-15
- [x] M10. **Demo data and UI tests**. Done 2026-12-15

**Phase 1e: feedback from the 2026-12-18 run**
- [x] J1. **Watch announces the swallowed push** own alert with sound and haptic in `willPresent`. Done 2026-12-19
- [x] J2. **Check-in chat follows a long typed answer** scroll to the end on every message and step. Done 2026-12-19
- [x] J3. **Coach text and pinned card agree** every check-in proposes again; open injury note holds the step-up. Done 2026-12-19
- [x] J4. **Rest days** < 44 h doesn't count toward stepping up; rest line on Today and the watch; recovery facts for the coach. Done 2026-12-19

**Phase T: the 10-week plan**
- [x] T1. **Plan data** the 10-week table with roles. Done 2026-12-19
- [x] T2. **Rules with roles** the fold by role. Done 2026-12-19
- [x] T3. **Optional Easy and day counts** 76 h Easy window, automatic (Skip dropped). Done 2026-12-19
- [x] T4. **Watch follows the plan on its own** own fold without the phone. Done 2026-12-19
- [x] T5. **Migration 8 → 10 weeks** planVersion, SyncProtocol 3. Done 2026-12-19
- [x] T6. **Complaint score in the check-in** 1–10 slider, score table. Done 2026-12-19
- [x] T13. **Test check-in** ran whole, talk test, benchmark. Done 2026-12-19
- [x] T7. **Half step instead of the taste** taste retired. Done 2026-12-19
- [x] T8. **Phone UI** Today, Plan tab, check-in, demos. Done 2026-12-19
- [x] T9. **Watch UI** role line, demos. Done 2026-12-19
- [x] T10. **Coach facts only** roles, complaints, Easy taken. Done 2026-12-19
- [x] T11. **Docs** plan docs for 10 weeks. Done 2026-12-19
- [x] T14. **Score own runs on what was run, as a plan session** `position(of:)`, 2 of 3 to catch up. Done 2026-12-20
- [x] T12. **Verify with tests** watch-alone fold, phone's plan wins, complaint and test "not yet" UI tests. Done 2026-12-20
- [x] T16. **Typed answer at the complaint question keeps the slider** not moved: asks how bad. Done 2026-12-21
- [x] T17. **Complaint slider answers the injury note** named in the question, closes after 3 good runs. Done 2026-12-21
- [x] T15. **T5 hand placement removed** diagnostics row, `PlacedPlan`. Done 2026-12-21
- [x] DR1. **Report model** `DiagnosticReport`, plan snapshots, tolerant decoding. Done 2026-12-21
- [x] DR2. **Before snapshot** stored at the start of the check-in. Done 2026-12-21
- [x] DR3. **Finalize and keep locally** at the choice, on close or at the next run; 3 weeks. Done 2026-12-21
- [x] DR4. **Reports server** encrypted `PUT`/`DELETE /reports`, bucket. Done 2026-12-21
- [x] DR5. **Phone upload** queue, consent sheet, off deletes. Done 2026-12-21
- [x] DR6. **Report a problem to the developer** in History, own upload. Done 2026-12-21
- [x] DR7. **Pull and replay** `server/scripts/reports pull`, `ReportReplay`. Done 2026-12-21
- [x] DR9. **Complete plan in the report** before, offered and after; `AppModel.trainingPlan`. Done 2026-12-22
- [x] DR10. **End to end against the real server** three simulated runs, PDF. Done 2026-12-22
- [x] DA1. **Scaleway cost snapshots** `dashboard collect`, hourly by launchd. Done 2026-12-22
- [x] DA2. **App version with every request** header `X-App-Version`, version+build. Done 2026-12-22
- [x] DA3. **Usage counts on the server** `usage_counts` per hour, version and event. Done 2026-12-22

**Phase CI: coach insight on the new plan**
- [x] CI10. **Golden set for rules and limits** 86 judged scenarios in `swift test` (`GoldenSetTests`), PDF in docs/golden-set. Done 2026-12-23
