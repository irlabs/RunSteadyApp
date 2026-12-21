# Tasks

Open work, a one-line list of done tasks, and the decisions that still constrain the work. Full history and reasoning: grep [TASKS-ARCHIVE.md](TASKS-ARCHIVE.md) by task ID (e.g. `grep -n 'H13\.' TASKS-ARCHIVE.md`). When a task is done, move its full entry to the archive and leave a one-liner under Done.

## Active decisions

Superseded decisions and the full wording of these: TASKS-ARCHIVE.md. Phase 1d and Phase S decisions sit with their open steps below.

**Coach and rules**
- Code computes the facts, taps give the reasons, the coach (`claude-haiku-5-5`, default settings) asks and talks. Nothing changes the schedule from the model's reading of free text (typed check-in answers included); only taps or deterministic code. Why: the plan must stay predictable and safe.
- One exception: injury notes the model extracts may make the plan more careful (an open note holds any step-up, early or regular, keeps a schedule of the runner's own that's no harder, and counts as pain for the coach: no schedule-editor tip; J3), never less. The extractor can open a note but never resolve one (that would loosen the plan); notes age out after ~3 weeks without a mention, or the runner deletes them in History.
- Coach notes show in the check-in only, not on Today (reason not recorded).
- Plan changes the rules propose (step back for long walks, early step-up, catching up) are offered on a card, never applied automatically; ignoring the card means the safe option (Stay steady / Keep mine). Why: the runner decides.
- Rule state (early step-ups, last step-back, declined step-ups) is derived from session history in the fold; nothing extra is stored. Why: nothing to store or sync, old data stays valid.
- Progress is judged on what was run, not on what was planned: pain-free extra rounds and longer runs count as progress (2 of the last 3 runs), complaints, shortened runs and long walks count against. The plan is the proposal, the result is the evidence. Own runs score onto a plan session (Settle, Stretch, test, goal), not a week; at most one week past the current session per step, when 2 of the last 3 good own runs reach it (T14). Good = checked in, so the watch alone never counts own runs.
- Complaints count on any session, manual ones included (as the plan's Settle): the score table of Phase T (3 = same session, 4+ = an easier week's Easy, 7+ = week 1). Old `knee` answers map to 1/3/5 (T6).
- The 10-week plan (Phase T): each week a Settle, a Stretch (week 6: the test) and an optional Easy (week 10: Stretch, Easy, Goal); the fold places every planned run where it ran and moves on by role. The taste (M8) is retired: the Stretch is the built-in taste; two kept-off step-ups offer a half step (T7). Day counts start to start with 4 h grace (`DayCount`).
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

## Phase T: the 10-week plan, on phone and watch

Goal: replace the 8-week plan (one session, three times a week) with a 10-week plan where each session has a job, and make phone and watch follow it, the watch also on its own. No AI coach input in this phase; the coach only gets the facts it needs not to contradict the plan. Discussed 2026-12-18, after comparing five Dutch beginner plans (Run2Day, Runner's World NL, De Hardloopwinkel, Isala/VSG): artifact "Beginner plans compared" (https://claude.ai/artifact/FCfnPh86VMwfBbSVP8RWe2, copy in [docs/beginner-plans-compared.html](docs/beginner-plans-compared.html)), tips in [docs/coach-tips.md](docs/coach-tips.md).

### Decisions (Dirk, 2026-12-18)

- **Three roles a week:** Settle (familiar: last week's step as even repeats), Stretch (this week's step: longer run, more running or shorter walks), Easy (lighter, **optional**, last). Week 6: Settle, Test (15 min non-stop), Easy. Week 10: Stretch, Easy (optional), Goal (30 min, the final test).
- **Test in week 6, in the free plan too** (as Isala and Run2Day halfway): 15 min non-stop and nothing else; the week runs less in total so the runner starts fresh. Check-in for a test: "Did you run the whole 15 minutes?" (filled in from the watch: no pause, skip or early end; the runner can correct it), "How did the end feel?" (talk test: sentences / a few words / out of breath; the existing effort answer), complaint score. Whole: passed (out of breath too), on to week 7, kept with its distance as a benchmark ("15 min, 1.9 km"). Not whole: "not yet" = a hard Stretch (Easy, then the test again). The goal run asks the same for 30 min, and Today compares it with week 6. The test exceeds the usual growth step (10 → 15); week 7 then trains at 15. The paid coach may move it (week 5 adventurous, week 7 cautious) or add a 20-min test (CI5, CI6).
- **10 weeks** by default (free tier). The paid coach slider may change the length later (CI6).
- **Shape:** Run2Day's steps in weeks 3–5 and 9–10; Isala's volume (30+ min of running with breaks from week 7, before the breaks go); small steps at the end (longest run 15 → 20 → 25 → 30); an easier finish (Easy before the goal run). Budget: the runner has about 40–45 min, so the running part (blocks, without warm-up/cool-down) stays ≤ 35 min.
- **Optional Easy, also without the phone:** after a Stretch, a run started within 3 days is the Easy; a later run skips it and starts next week's Settle. Long breaks keep today's gap rules (repeat at 6 days, back one week at 12, two at 24). **No Skip button** (Dirk, 2026-12-19, replaces T3's "Skip, start week n"): running or not decides it; to do more within the 3 days, edit the session.
- **Day counts with 4 hours' grace,** start to start (runners run at roughly the same time of day): "within 3 days" lasts until 76 h after the Stretch started, 48 h rest (J4) is met from 44 h, gap rule "n days" from n × 24 − 4 h. One shared constant and helper in RunSteadyKit, used by phone and watch.
- **Taste (M8) retired:** the Stretch is the built-in taste. Kept from M8 (b): after the step-up was kept off twice, offer a gentler half step.
- **Complaint score (Isala's VAS):** 1–10 after a run, where complaints are anything that holds you back (pain, stiffness, irritation, tiredness, illness). 2 or less: go on. 3: same session again. 4 or more: back down. What comes next (never before week 1):

  | Score | After a Settle (week n) | After a Stretch or test | After an Easy |
  |---|---|---|---|
  | 1–2 | next session | next session | next session |
  | 3 | same session again | same session again | same session again |
  | 4 | Easy of week n−1 | Easy of week n | that Easy again |
  | 5–6 | Easy of week n−2 | Easy of week n−1 | Easy of one week earlier |
  | 7–10 | back to week 1 (Isala) | back to week 1 | back to week 1 |

  After the recovery Easy the plan continues from there: the recovery Easy takes that Easy's place in the plan, so 2 or less → the Settle of the week after it (e.g. 4 after week 5's Stretch: week 5's Easy, then week 6's Settle; 5–6 after it: week 4's Easy, then week 5's Settle). Score 3 or more on the recovery Easy: its own row (After an Easy) applies. In Phase CI the coach may step back up quickly from week 1 while runs stay complaint-free (CI5). Old `knee` values: `none` ≈ 1, `mild` ≈ 3, `painful` ≈ 5 (today's "one week back"). In the check-in now (T6); offered by the AI coach whenever a complaint comes up in the chat in Phase CI (CI3).
- **The plan** (minutes; `n × run/walk`, `a-b-c / w` = runs a, b, c with walks w between; warm-up and cool-down 5 min each, not counted):

  | Week | Focus | Settle | Stretch | Easy (optional) |
  |---|---|---|---|---|
  | 1 | Find an easy rhythm | 8 × 1/2 | 1-1-2-1-1-2-1-2 / 2 | 6 × 1/2 |
  | 2 | First three-minute runs | 6 × 2/2 | 1 × 2/2, 4 × 3/3 | 8 × 1/2 |
  | 3 | More of them, shorter walks | 4 × 3/3 | 6 × 3/2 | 6 × 2/2 |
  | 4 | Five-minute runs | 4 × 4/3 | 4 × 5/3 | 5 × 3/2 |
  | 5 | First ten minutes non-stop | 4 × 6/3 | 6-10-6-6 / 2-3-2 | 4 × 4/2 |
  | 6 | Test: fifteen minutes non-stop | 4 × 7/2 | **Test** 15 | 4 × 5/2 |
  | 7 | 30 minutes of running, fifteen at a time | 3 × 10/2 | 15-10-5 / 2 | 3 × 7/2 |
  | 8 | Eighteen minutes | 2 × 15/3 | 18-12 / 3 | 3 × 8/2 |
  | 9 | Twenty minutes non-stop | 18-12 / 2 | 20-12 / 2 | 3 × 8/2 |
  | 10 | Thirty minutes non-stop | Stretch 25-7 / 2 | Easy (optional) 2 × 10/2 | Goal 30 |

### Steps

- [ ] T16. **Bug: typed answer at the complaint question drops the slider** (Dirk's run 2026-12-20, `df025e98`): slider set to 3, then text typed ("tendons better, not pain-free yet") and sent → stored as complaints 1. `sendTypedAnswer` calls `choose(complaint: 1, typed: true)` (`CheckInView.swift:294`); the slider only counts via its Next button. Decided (Dirk, 2026-12-20): the text is kept (note, coach); a slider that was moved counts as the answer; if it wasn't moved, the check-in doesn't move on but asks how bad the feeling is, to answer with the slider (None stays possible). Phone UI tests: move slider + type → slider's score stored; type only → the follow-up question, then the slider's score. Reading a score from the text: CI3.
- [ ] T17. **Injury notes: the complaint slider answers them, no coach questions** (same run: the coach ended by asking about the tendons, already answered in a typed answer; an AI "it's over" restarted the 21 days). Decided (Dirk, 2026-12-20), TDD in RunSteadyKit (`CoachNotes`) where possible:
  1. **No closing questions about notes:** drop the "[ask about this once]" marking and the follow-up rule in the wrap-up prompt (`CheckInView.wrapUp` `asking`, `Coach.followUpRule`, the scripted coach's "Last time you mentioned"). Open notes stay in the prompt as context. `followUp` is no longer used for questions (remove, or keep for Phase CI).
  2. **The complaint question names the open injury note** (the last mentioned one): "Any complaints? Last time: tendons. How are they now?" (note text, cut short; the slider's generic note reads "Last time: 3 out of 10"). Without an open injury note: unchanged. No extra card.
  3. **The slider answers that note:** 3+ = same or worse: a mention (21 days restart, as now in `noteComplaint`), the good-run count back to 0. 2 or less = better: no mention, the 21 days don't restart.
  4. **Closes after 3 runs in a row with complaints ≤ 2** (checked in; 1 counts like 2); only a 3+ resets the count, a text mention doesn't. Still also after 21 days without a mention, or deleted by hand.
  5. **An AI "resolved" for an injury note counts as nothing** (today it counts as a mention and restarts the 21 days, `CoachNotes.apply`). A text mention still counts.
  Tests: kit (count, reset, close, AI resolve ignored); phone UI: open note → the question names it, no closing question about it. Phase CI: CI9.
- [ ] T15. **Remove the T5 hand placement** once own runs are seen to score right on device (T14; check with a few Phase DR reports): the diagnostics "Plan position (T5)" row, `PlacedPlan` (Storage.swift) and its uses in `RunSteadyApp.place`, `followSilently`, TodayView, PlanView, DemoData and `testDiagnostics` (`placePlan`).

## Phase DR: diagnostics reports

Goal: enough real cases to judge whether `ProgressionPlan.position(of:)`, the rules and the coach behave right. After every check-in the phone records a replayable report; with consent (opt-in) it goes to the server, stored encrypted. The runner can also report a problem with a run from History. Replaces the transcript part of ST9. Discussed 2026-12-21.

### Decisions (Dirk, 2026-12-21)

- **For everyone, off by default** (free tier too: the rules and `position(of:)` run there, the scripted coach's Q&A still counts). Until ST3 exists the switch lives in the hidden diagnostics screen, stored in UserDefaults under the key ST1's `AppSettings` will use. **TestFlight needs a visible switch** (ST3, or at least a minimal Privacy row) before the first external build (LAUNCH B1).
- **One report per check-in, final at the choice** (Use this / Keep mine / OK). If the runner chats on after the choice, it's final when the check-in closes (X); if the app dies in between, when the next run arrives. Later chat lines are part of the Q&A. Check-ins without a choice get no report (their runs show in the next report's history).
- **Before snapshot when the check-in starts**, stored with the session; never recomputed. Why: in Phase CI the coach may change the runner's progress and the plan itself, so the fold can't rebuild the earlier state.
- **Replayable:** each report holds the full session records, check-ins and chats of the last 4 weeks (all data, laid out as in the app, not just what today's rules read), so changing a rule from "last 3 runs" to 5 or 8 needs no new data.
- **Contents:** all settings (app + watch version and build, `SyncProtocol`, `planVersion`, coach mode: model id or scripted + `promptVersion`, active manual schedule, dismissed suggestion, `structuralDeclinedAt`, heart rate inputs as age only, time zone, device model and OS of phone and watch, `AppSettings` once ST1 lands); the planned schedule; the actual run; the plan and the runner's progress in it, before and after; the injury notes, before and after; the whole Q&A (coach and runner); the proposed plan; the accepted plan and which choice was made.
- **Always recorded locally, kept 3 weeks** (by finalize time, sent or not). Turning the switch on sends every unsent report in that window, also those from while it was off. Why: someone who just saw something strange turns it on, and only the earlier data shows what happened. The consent text says so: "Turning this on also sends your reports from the last 3 weeks."
- **Reporter id:** a random id the phone makes the first time the switch goes on, kept across off and on again, separate from the K3 install id (requests authenticate with the install credentials; the bucket holds only the reporter id, so reports and push data share no key).
- **Off = deleted:** turning the switch off deletes everything stored under the reporter id on the server and drops unsent local reports from the upload queue (GDPR consent text, ST9).
- **Server storage:** its own private bucket `runsteady-reports`; the `api` function encrypts each report with AES-GCM (key as a function secret, outside the repo) before storing, whatever Scaleway's own encryption does. Kept 180 days (bucket lifecycle rule, no CRON work). Rewritten cases with no ids, dates or personal details may become test fixtures without limit (ST9's rule).
- **Upload one report at a time** (idempotent `PUT` per report: progress survives, no body-size limits, no 90 s cold-start timeout on a batch): after finalize, on app launch/foreground, and when the switch turns on (backlog oldest first). Network error or 5xx: stop, retry on the next foreground. 4xx on one report (too big, schema rejected): mark it `rejected`, keep it locally, log it in diagnostics, go on with the next. No background URLSession. The watch sends nothing; its runs reach reports through the phone's history.
- **Runner's feedback only from History, never in the chat:** "Report a problem to the developer" on a session that still has a local report. Why: feedback in the check-in would look like it steers the coach, which it can't (only a later fix for everyone can). Text under the field: "This doesn't change your plan or the coach. It helps us fix the app." Stored as its own object next to the report (the report stays as finalized; several per session allowed). With the switch off, tapping it asks "Feedback is sent with this run's diagnostics report. Turn on diagnostics reports?" [Turn on and send] / [Cancel].

### Steps

- [ ] DR1. **Report model** in RunSteadyKit (TDD): `DiagnosticReport`, `Codable`, `schemaVersion`, decoding tolerant to missing keys. Header (reporter id, session id, started/finalized times, `ReportSettings` with everything listed in the decisions; `AppSettings` as an optional nested field for ST1), planned schedule, actual run (`SessionRecord`), `before` and `after` (plan snapshot, progress in it as `position(of:)`/`PlanInfo`, injury notes), `history` (all sessions with check-ins and chats of the 4 weeks before this run), Q&A (the chat, typed answers), proposed plan, accepted plan + choice (`useThis`, `keepMine`, `ok`). Add a `promptVersion` constant to `Coach.swift`. Tests: round trip, an older JSON with missing fields decodes, the history window is 4 weeks and complete.
- [ ] DR2. **Before snapshot** when the check-in starts: plan, progress and injury notes, stored on `StoredSession` (optional field, older stores still open). A reopened check-in keeps the first snapshot.
- [ ] DR3. **Finalize and keep locally:** build the report at the choice, or on close (X) after chatting on, or when the next run arrives; SwiftData `DiagnosticReport` (id = session id, `finalizedAt`, `sentAt`, `rejected`, `payload`), recorded whether the switch is on or not; prune after 3 weeks at launch. Switch "Diagnostics reports" in the hidden diagnostics screen (UserDefaults key shared with ST1), reporter id made on first turn-on (Keychain or UserDefaults). Diagnostics shows count, unsent, rejected.
- [ ] DR4. **Server** (`server/`, pytest): bucket `runsteady-reports` (deploy scripts, lifecycle rule 180 days); AES-GCM encryption with a key from the function's secrets (`.env` locally); routes on `api`: `PUT /reports/<session-id>` and `PUT /reports/<session-id>/feedback` (stored as `reports/<reporter-id>/<yyyy-mm-dd>-<session-id>.json` and `reports/<reporter-id>/feedback/<session-id>-<timestamp>.json`), `DELETE /reports` (deletes the reporter's prefix). Install auth (K3b), rate limit like the relay, size cap (~1 MB gzip), envelope check only (schema version, ids), content stored as is. Log line `feedback reporter=… session=…` (ids shortened) for Cockpit (K0g). Check whether Scaleway encrypts at rest by default / supports SSE-C, and note it.
- [ ] DR5. **Phone upload:** queue as in the decisions (one at a time; after finalize, on foreground, on turn-on with the 3-week backlog oldest first; 5xx/network stop, 4xx → `rejected` and go on; `sentAt` only on 2xx). Turning off: `DELETE /reports`, clear the queue. Consent sheet on turn-on with the 3-week sentence. UI test with a stub server (or a fake uploader): backlog sent in order, a 4xx doesn't block, off deletes.
- [ ] DR6. **"Report a problem to the developer"** in History: on sessions with a local report; text field + the note from the decisions; separate feedback upload with the same retry rules; with the switch off the turn-on sheet first. Phone UI test.
- [ ] DR7. **Reading:** `server/scripts/reports pull` lists, downloads and decrypts new reports and feedback into a gitignored `reports/` folder (one folder per reporter id). `ReportReplay` test helper in RunSteadyKit: loads a report, re-runs the fold and `position(of:)` on its history, compares with the recorded `after` and proposed plan; a difference means a rule changed or a bug. Bad cases become fixtures only after removing ids, dates and personal details.
- [ ] DR8. **Verify:** `swift test`, `uv run pytest`, both `xcodebuild test` schemes; device round: switch on with a backlog (all sent), a few runs (one report each, final at the choice), feedback from History, `pull` + `ReportReplay` on my own reports, switch off (server prefix gone).

## Phase CI: coach insight on the new plan

Goal: the paid AI coach uses what the plans teach (tips, complaint score, volume before continuity) and makes finer proposals from the last weeks' progress, the runner's reports and the coach style slider (cautious ↔ adventurous), which may also set the plan's length. Free tier: the 10-week plan of Phase T, unchanged. Builds on Phase T, LAUNCH C2 (evals), C5 (AI steering) and Phase S ST6 / LAUNCH N5 (slider). Rule: the AI proposes, code checks against hard limits and falls back to the rule's session; nothing changes the plan from the model's reading of free text, only taps or code (Active decisions).

### Steps

- [ ] CI1. **Progress facts for the coach** (code, TDD): per recent week: sessions run, Easy taken or skipped, Stretch outcome, repeats and step-backs, complaint scores and effort (trend), hours between runs (J4), extended or shortened runs and walks. One compact block in the prompt; the model never computes them.
- [ ] CI2. **Tips from the beginner plans:** [docs/coach-tips.md](docs/coach-tips.md) as a compact prompt section (or bundled resource). When the runner reports experiences (heavy legs, out of breath, shins, missed week, wants to run daily, losing motivation), Steady picks a fitting tip and words it in its own voice; never diagnoses, names no brands or shops. Keep the file the single source; refresh it when sources change.
- [ ] CI3. **Complaint slider from the chat** (same table as T6): when the runner mentions a complaint anywhere in the chat (typed check-in answers, later messages), the model only detects it and the app shows the complaint-score slider card (T6); the runner's tap feeds the rule. A missed detection falls back to the check-in question. Evals: English and Dutch phrasings, mild vs. sharp, jokes and non-complaints.
- [ ] CI4. **Hard limits** in RunSteadyKit (TDD), derived from the plan's design: running part ≤ the runner's time budget (default 35 min, 45 with warm-up/cool-down), longest-run growth per step (about ×1.5 below 10 min, about +33 % above), weekly running growth, ≥ 48 h before a Settle or Stretch, no step up with complaint ≥ 3, never past the score table's step-back, an open injury note or after a gap. One validator for every AI proposal, with the rule's session as fallback (C5).
- [ ] CI5. **Finer AI proposals** (C5 on the new plan): from CI1's facts and the slider, the coach may propose a variant within the limits: an extra Settle, a half step, a longer or shorter walk, more volume before a longer run, skipping or keeping the Easy, a quick climb back from week 1 after a 7+ score while runs stay complaint-free, and when to test (week 5 adventurous, week 7 cautious, or an extra 20-min test). Uses the test results (passed easily, out of breath, not yet) and benchmark distances. Offered on a card (Use this / Keep mine), never applied automatically. Compare C5's options A (pick profiles/parameters) and B (write sessions) in the C2 harness.
- [ ] CI6. **Slider sets the plan length** (with ST6 / N5, paid only): generated in code from the 10-week base, validated by CI4. Cautious: about 12–14 weeks (planned consolidation weeks, as De Hardloopwinkel repeats weeks 3–4 and 7–9). Middle: 10 (the free plan). Adventurous: about 8 (steps merged, never past the limits). Also tunes the rule thresholds (Easy window, early step-up) and places the test (about halfway; adventurous may test earlier or add a 20-min test). Changing the slider mid-plan maps the runner to the matching week (by `position(of:)`).
- [ ] CI8. **Runner's rules as building blocks** (paid; code TDD in RunSteadyKit). The runner asks for a lasting change in their own words; the model only translates it into structured building blocks, code applies them after the rules pick the session (`position(of:)` judges the session before the change), CI4 checks the result and falls back to the plan's own session. A tap applies a rule ("Use from now on / Just this time"), the Plan tab lists active rules with Remove, rules sync to the watch like ST4 settings. Each rule has a scope, a lifetime and an apply order. Chosen over a fixed list of known rules (too narrow) and the model writing sessions (C5 option B: limits only, phone and watch can't recompute it). Catalogue, with what each block does, what's for later and what's left out: [docs/runner-rules.md](docs/runner-rules.md). First set: opening run, run order, Easy required, minimum walk, tests off, hold, two runs a week, time budget, goal from a distance; the rest of the catalogue after that; "Later" waits for a fast-run block type. Requests no block covers → "preference" note.
  Evals in CI7 (each example, combinations, a request that conflicts with a hard limit, one nothing covers).
- [ ] CI9. **Other complaints and "it's over" from the chat** (after T17, with CI3): a complaint in the check-in about something other than the open injury note (or a second open injury note not mentioned) gets its own slider question; an AI "it's over" for an injury note shows a card in the chat ("Sounds like it's gone: close the note?") instead of counting as nothing.
- [ ] CI7. **Evals and verify:** C2 scenarios for CI2–CI6 (sore + adventurous, always doing more, skipping every Easy, complaint 3 twice, long gap at week 9); `swift test`, both schemes; a device round over a few weeks with the coach on.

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
5. **Usage feedback:** *(2026-12-21: transcripts moved to Phase DR's diagnostics reports, offered to everyone; ST9 keeps the counters only, and the paid/AI-consent condition below applies to them alone.)* anonymous counters **and** coach transcripts, sent to the Scaleway `api` function. Fully opt-in, off by default, only offered with the AI coach (paid + AI consent N6). Feeds LAUNCH B3, L1, L2. Opt-out deletes everything stored for that install. What was already learned from it stays: changed rules, prompts and eval scenarios. Rules for that: transcripts never go into the repo or the C2 set as they are, only as rewritten cases with no ids, dates or personal details. Counters are stored only as aggregates. Privacy text (L1) says so: "opting out deletes your data; improvements already made from anonymised data stay" *(verify wording with GDPR, Recital 26)*. Raw data is kept 90 days (purged by `push-cron`, like idle installs).

### Steps

- [ ] ST1. **Settings model** in RunSteadyKit (TDD): `AppSettings` struct, `Codable`, defaults (tone middle, warm-up/cool-down 5 min, voice en-GB, reminders off, feedback off), decoding tolerant to missing keys so older stored values load.
- [ ] ST2. **Phone store:** persist `AppSettings` (UserDefaults/`@AppStorage` or SwiftData, pick one), observable from `AppModel`.
- [ ] ST3. **Settings screen** (`RunSteady/SettingsView.swift`): entry point (gear on Today or a tab in `RunSteadyApp.swift:323`), sections Coach / Run / Voice / Notifications / Privacy. Tone as a discrete slider with labels; minute steppers like the schedule editor; locale picker; two toggles. Footer: app version. Move the hidden diagnostics entry here? (decide). Privacy gets the "Diagnostics reports" switch (moved from the hidden diagnostics screen, same UserDefaults key, Phase DR).
- [ ] ST4. **Sync to watch:** add settings to the application context next to the plan (`Shared/Connectivity.swift`). Watch stores the last received settings, uses defaults without a phone. Bump `SyncProtocol.current` if the payload change is breaking.
- [ ] ST5. **Default warm-up/cool-down** (TDD): `Progression` (and later the C5 AI plan) takes them as input instead of 300; plan re-sent on change. Manual schedules untouched.
- [ ] ST6. **Coach style slider** (needs P1 subscription state and C5): 5-step slider, paid only. Level goes into the coach prompt and the C5 steering request; validation in RunSteadyKit stays the same at every level (TDD: hard limits hold at level 5). Free tier: fixed middle profile, slider greyed out with an upgrade hint.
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
