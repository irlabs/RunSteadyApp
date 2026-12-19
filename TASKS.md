# Tasks

Open work, a one-line list of done tasks, and the decisions that still constrain the work. Full history and reasoning: grep [TASKS-ARCHIVE.md](TASKS-ARCHIVE.md) by task ID (e.g. `grep -n 'H13\.' TASKS-ARCHIVE.md`). When a task is done, move its full entry to the archive and leave a one-liner under Done.

## Active decisions

Superseded decisions and the full wording of these: TASKS-ARCHIVE.md. Phase 1d and Phase S decisions sit with their open steps below.

**Coach and rules**
- Code computes the facts, taps give the reasons, the coach (`claude-haiku-5-5`, default settings) asks and talks. Nothing changes the schedule from the model's reading of free text (typed check-in answers included); only taps or deterministic code. Why: the plan must stay predictable and safe.
- One exception: injury notes the model extracts may make the plan more careful (block an early step-up; J3 extends this to the regular step-up), never less. The extractor can open a note but never resolve one (that would loosen the plan); notes age out after ~3 weeks without a mention, or the runner deletes them in History.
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
- Phone locked + watch worn: the push sounds on the watch, and is swallowed silently while the watch app is in front. Accepted: the wrist alert is enough. (J1 changes this: the watch will announce it itself.)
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

- [ ] M11. Verify: `swift test`, both `xcodebuild test` schemes, a device run with an exercise block. 2026-12-15: `swift test` (291) and both schemes pass (watch `testFullSession` once crashed inside XCTest’s automation support, "quarantined due to high logging volume", passed on rerun). 2026-12-19 rerun: `swift test` (291) and iOS scheme pass; watch `testFullSession` again failed once ("Lost connection to the application"), passed on rerun alone. **Open:** device run with an exercise block (+1 min, 30 s reminders, exercise in the Health workout and run summary) and a mix. Taste offer dropped from the device check (2026-12-19): T7 retires it; unit tests and `-demoTasteOffer` cover it.

## Phase 1e: feedback from the 2026-12-18 run

Run 103a3c6d (own schedule 3 × 8 / 1:30, 4 rounds, 4.74 km, v0.8.8). Logs: `logs/RunSteady-{watch,phone}-log-1797599192.jsonl`.

- [ ] J1. **Watch alert when the push is swallowed.** Seen: run ended 09:07:52, the relay pushed at 09:09:31 (`Run ended … sent … (app foreground)`), the watch app stayed in front until 09:09:39, so the phone's (locked) push reached the watch silently; Dirk saw it on the phone screen but heard and felt nothing. Wanted: when the watch app is in front as the push goes out, the watch itself announces it with sound + haptic, with its own text: "Welcome back. Review your run on your iPhone" (new string, not `checkin.prompt.*`). Changes the Active decision "Phone locked + watch worn … swallowed silently … Accepted"; update it when done. **Trigger: the forwarded push itself** (decided 2026-12-18). The watch app has no `UNUserNotificationCenter` delegate yet, likely why the push vanished. Add one: in `willPresent` for the check-in push (collapse id = run id), play sound + haptic and show the watch's own text, and return `[]` so the phone's text isn't shown on the watch. App in background → no `willPresent`, the push shows as usual, so never both. **Must hold:** the original push stays unread in the phone's Notification Center; the watch handling it must not count as read/dismissed there. Fallback trigger if `willPresent` isn't called: `/run-ended` answering `pushed: true` while the app is in front. Not sure (check on device, Series 5 watchOS 10 and Series 11): `willPresent` is called for a forwarded iPhone push while the app is active *and* while inactive (wrist down); returning `[]` keeps the push on the phone (check the phone's Notification Center, and the phone log's "n notification(s) in Notification Center"); if not, try returning `[.list]` or another option that leaves it on the phone, or switch to the fallback; whether an in-app alert + `WKInterfaceDevice.play(.notification)` is needed for sound and haptic while inactive. **Test from watch diagnostics:** reuse "Run ended upload" (`RunEndedUpload.test`: a real `/run-ended` with a new run id, so a real push through APNs, and the app is in front while you tap it). Lock the phone, tap it, keep the watch app in front (once with wrist up, once wrist down) → watch sounds/buzzes with its own text, the phone still shows the push unread. Log in the watch delegate (`Diag.log("Notify", …)`: `willPresent` called, app state, run id) so the result shows in the watch log. If the reminder push (10 min, `reminder-<run id>`) gets in the way, give the button a choice or a longer reminder.
- [ ] J2. **Check-in chat doesn't follow a long typed answer.** Seen (screenshot 1): a long typed answer to "Any trouble with knees or muscles?", then the extra-round question ("You added 1 extra round. What made you go on?") and its buttons arrived, but the chat stayed on the typed answer, question out of view. Third try after G6 and H3. Guess, not verified: G6 only scrolls when the *old* position was within 60 pt of the bottom; a tall bubble, the keyboard closing and the next question come close together, so a check lands mid-scroll (> 60 pt) and is skipped. Direction: stop relying on the heuristic for our own messages: scroll to the end on every new message and every step change (after layout, as `scrollToEnd`), keep "leave it alone when scrolled up" only for changes the runner didn't cause; consider `.defaultScrollAnchor(.bottom, for: .sizeChanges)` (iOS 18). UI test: type a multi-line answer, expect the next question visible.
- [ ] J3. **Coach text and pinned card disagree on the next session.** Seen (screenshot 2): Steady said "Your next session is 2 × 12 min run / 1 min walk, as planned", the card showed "My schedule 3 × 8 / 1:30" (Manual) with OK. Cause (logs + code): on 12-17 Dirk took Week 6 · Session 1 (2 × 12 / 1); this morning (08:18) Dirk switched to their own 3 × 8 / 1:30 and tapped Keep mine, which dismissed the step-up suggestion. After the run the rules again said Week 6 · Session 1 (advance, same key), so the card showed the active manual plan with OK (`choice` → `.confirm`, dismissed), but `Coach.systemPrompt` only gets `context.suggestion` ("Next session: week 6 … 2 × 12") and never the active plan or the dismissal. Same message also mixed "rest, see a physio" with "set your own in the schedule editor": the pain was typed, so `knee` stayed `.none` and the pain rule (`editorRule`) didn't apply.
  **Decided (Dirk, 2026-12-18):**
  1. **Every check-in proposes the next session.** A Keep mine / Ignore was for the run it was made for; after a new run the check-in offers the rules' proposal again (Use this / Keep mine), even with the same key as a dismissed one. So `dismissedSuggestion` doesn't hide the check-in's card (Today may still honour it until the next run). Steady names the same session the card shows, always. Fits M8 (b): each re-offer that's kept off counts as a decline.
  2. **An open injury note holds the step-up.** Typed pain (an injury note from the extractor) blocks the regular step-up too, not only the early one: the rules propose staying on the easier session (on a manual plan that's easier: keep it), and Steady offers to stay. Still only ever more careful, never less. An open note also counts as pain for `editorRule` (no schedule-editor tip). Changes the Active decision "injury notes … block an early step-up"; update it when done. TDD in RunSteadyKit.
  3. Steady should know the load behind it (Dirk's read: age + two days in a row + yesterday's extra round strained the tendons); see J4.
- [ ] J4. **Rest days: at least 48 h between runs.** Dirk ran 12-17 (with an extra round) and 12-18, then had sore tendons on the sides of both lower legs. Common beginner plans (and PLAN.md: "about three sessions a week with rest days") want ~48 h between sessions; the rules don't know about it yet. Today the coach only gets "Yesterday: …" in the recent runs and isn't told what it means. Code computes the facts (hours since the previous run, runs in the last 7 days, extra rounds) and gives them to the coach with a line on why rest matters; TDD in RunSteadyKit.
  **Decided (Dirk, 2026-12-18):**
  1. **A run less than 48 h after the previous one holds the step-up** (start to start, with 4 h grace: from 44 h counts as rested; T3): it doesn't count toward stepping up, so the plan proposes staying on the current week (more careful, never less, like J3's injury note). Steady says why, gently, in the chat (e.g. that a rest day first helps).
  **Rest line (Dirk, 2026-12-19, replaces "nothing on Today"):** while the previous run started less than 44 h ago, Today shows "Rest day • wait until …" (`moon.zzz`, secondary color, no orange, no countdown) in place of the watch line ("On your watch", "Sending to your watch…", "Your watch gets it when you open Run Steady"); "Watch has an older session" + Resend keeps priority. From 44 h the watch line is back (the 5 s `TimelineView` flips it, no extra timer). Shown after any run, also when the next session is a repeat (rest is for the tendons, not only the rule). "…" from `restedAt` = previous start + 44 h (T3's helper), always within ~2 days: the run's day → weekday ("until Wednesday"), the next day → "until tomorrow", the rested day → "until this morning / this afternoon / this evening"; the day starts at 05:00, not midnight: a rested time before 05:00 counts as that morning, and opening the app before 05:00 counts as the evening before (Wed 01:00 with rested Wed 03:00 → "until tomorrow"). Wording in RunSteadyKit (TDD with fixed clock and calendar: midnight, 03:00 rested time, app opened at 01:00), used by phone and watch. The watch start screen shows the same note (soft, the run can still start), from the watch's own last run, so it also works without the phone.
  2. **Steady explains the soreness from the load.** When soreness or pain is reported (tapped or typed) and the facts show a short recovery (< 48 h, extra rounds, runs close together), Steady links the two as the likely cause ("two runs within a day, with an extra round, give tendons no time to recover; that's likely why your shins feel it today") and turns it into the reason to keep it steady next time. That's Steady's character: explain, then motivate patience. Phrased as likely, not a diagnosis; the "not a doctor, see a professional if it lasts or turns sharp" line stays. Code provides the facts and the link; the model only words it.

## Phase T: the 10-week plan, on phone and watch

Goal: replace the 8-week plan (one session, three times a week) with a 10-week plan where each session has a job, and make phone and watch follow it, the watch also on its own. No AI coach input in this phase; the coach only gets the facts it needs not to contradict the plan. Discussed 2026-12-18, after comparing five Dutch beginner plans (Run2Day, Runner's World NL, De Hardloopwinkel, Isala/VSG): artifact "Beginner plans compared" (https://claude.ai/artifact/FCfnPh86VMwfBbSVP8RWe2, copy in [docs/beginner-plans-compared.html](docs/beginner-plans-compared.html)), tips in [docs/coach-tips.md](docs/coach-tips.md).

### Decisions (Dirk, 2026-12-18)

- **Three roles a week:** Settle (familiar: last week's step as even repeats), Stretch (this week's step: longer run, more running or shorter walks), Easy (lighter, **optional**, last). Week 6: Settle, Test (15 min non-stop), Easy. Week 10: Stretch, Easy (optional), Goal (30 min, the final test).
- **Test in week 6, in the free plan too** (as Isala and Run2Day halfway): 15 min non-stop and nothing else; the week runs less in total so the runner starts fresh. Check-in for a test: "Did you run the whole 15 minutes?" (filled in from the watch: no pause, skip or early end; the runner can correct it), "How did the end feel?" (talk test: sentences / a few words / out of breath; the existing effort answer), complaint score. Whole: passed (out of breath too), on to week 7, kept with its distance as a benchmark ("15 min, 1.9 km"). Not whole: "not yet" = a hard Stretch (Easy, then the test again). The goal run asks the same for 30 min, and Today compares it with week 6. The test exceeds the usual growth step (10 → 15); week 7 then trains at 15. The paid coach may move it (week 5 adventurous, week 7 cautious) or add a 20-min test (CI5, CI6).
- **10 weeks** by default (free tier). The paid coach slider may change the length later (CI6).
- **Shape:** Run2Day's steps in weeks 3–5 and 9–10; Isala's volume (30+ min of running with breaks from week 7, before the breaks go); small steps at the end (longest run 15 → 20 → 25 → 30); an easier finish (Easy before the goal run). Budget: the runner has about 40–45 min, so the running part (blocks, without warm-up/cool-down) stays ≤ 35 min.
- **Optional Easy, also without the phone:** after a Stretch, a run started within 3 days is the Easy; a later run skips it and starts next week's Settle. Long breaks keep today's gap rules (repeat at 6 days, back one week at 12, two at 24).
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

- [ ] T1. **Plan data** in RunSteadyKit (TDD): `Stage` holds its three sessions with their role (settle, stretch, easy, goal) and the table above; `Suggestion.schedule` picks by `sessionInStage`; `sessionsPerStage` stays 3 but the Easy is optional. Role `test` for week 6's Stretch, `goal` for week 10's last (both also tests). Invariant tests: running part ≤ 35 min, longest run per week never drops, Easy no heavier than that week's Settle, the steps of the longest run as in the table (2, 3, 3, 5, 10, 15, 15, 18, 20, 25/30). `level(of:)` (manual runs, mixes) compares against each week's Stretch.
- [ ] T2. **Rules with roles** (TDD, `ProgressionRules`): step up when Settle and Stretch went well (the Easy is never needed). Hard or incomplete Settle → Settle again; hard or incomplete Stretch → Easy (if taken), then the Stretch again. Easy: its pain and complaint count, its "went well" doesn't bank anything. Rework the early step-up (M8a) and M8b (manual runs at the plan level count) for roles; structural walking, gap rules, J3's injury-note hold and J4's 48-hour hold keep working (do J3/J4 first or alongside).
- [ ] T3. **Optional Easy and day counts** (TDD, shared code like `GapRule`, so phone and watch agree): the 4 h grace helper (start to start) for the Easy window (≤ 76 h), J4's 48 h rest (≥ 44 h) and `GapRule.days`; the session after a Stretch is the Easy when the run starts within the window, else next week's Settle; gap rules apply on top. Edge tests: Mon 07:00 → Thu 10:59 Easy, Thu 11:01 next week; 07:00 → two days later 03:30 rested. Today and the watch start screen show "Easy · optional" with a "Skip, start week n" action; a skip counts as "started the next week", not as a missed session.
- [ ] T4. **Watch follows the plan on its own.** Today the watch only runs the stored plan plus `GapRule`; it never moves on without the phone. After each run the watch folds its own stored sessions with the same `ProgressionRules` (no check-in: completed = went well, incomplete = repeat) and picks the next session, including T3. The phone's plan wins once it syncs (it has the check-ins), so a step the watch took can be undone; Today and the watch say so when it happens. Must hold: same inputs → same result on both (Active decision F15). Diag log of every watch-side decision.
- [ ] T5. **Migration 8 → 10 weeks:** stored `stageIndex` in session records and the active plan (phone and watch) change meaning. Map old records by `level(of: schedule)` on the new plan (or add a `planVersion`), old check-ins and the retired `.taste` decision must still decode. Bump `SyncProtocol.current` and `minimumWatch` (an old watch would run the wrong weeks). Test with stored v0.8.8 data.
- [ ] T6. **Complaint score in the check-in** (TDD for the rule): the knee question becomes "Any complaints? Pain, stiffness, tiredness…" with "None" (= 1) or a 1–10 slider with faces (Isala style). `CheckIn.complaint: Int?`; old `knee` values map in both directions (`none` ≈ 1, `mild` ≈ 3, `painful` ≈ 4+) so the existing pain rules, injury notes and coach facts keep working. Rule: the score table in Decisions (recovery Easy picked by role and week, 7+ back to week 1, clamped at week 1); a recovery Easy is not optional and isn't skipped by the Easy window. Score ≥ 3 opens an injury note, as "A little sore" does today.
- [ ] T13. **Test check-in** (TDD for the outcome): for the week-6 test and the goal run, the check-in asks the three test questions (Decisions); the watch reports whether the run block finished without pause, skip or early end. Passed / not yet per Decisions; keep distance and average pace of the test block on the record; Today shows the benchmark after week 6 and the comparison after the goal run. Watch: "Test · 15 min" on the start screen, no walk prompts in the block.
- [ ] T7. **Half step instead of the taste:** M8 (b) stays derived from history (step-up kept off twice); it now offers a half step: next week's Stretch with its longest run halfway between this week's and next week's (code builds it, Try it / Stay steady). Retire M8 (a) (taste earned by running extra: the Stretch covers it), `taste(of:)`, `-demoTaste*` and M9's chat taste request (or let the request offer the half step; decide when building). Update Phase 1d's decisions when done.
- [ ] T8. **Phone UI:** Today ("Week n of 10", the role and focus of the next session, optional Easy with Skip), Plan tab (each week with its three sessions and roles), check-in card. Demo seeds (`-demoSeed`, `-demoTasteOffer` replaced) and UI tests.
- [ ] T9. **Watch UI:** start screen shows the role, "optional" and Skip on the Easy; Welcome back texts with roles; demo args `-demoStage/-demoSession` cover the roles. UI test.
- [ ] T10. **Coach facts only:** the prompt and the scripted coach get the next session's role, Easy taken or skipped, and the complaint score, so Steady names the same session the card shows (J3). No new coaching yet (Phase CI).
- [ ] T11. **Docs:** PLAN.md (default progression), site/faq.md ("about 8 weeks"), LAUNCH B1 ("full 8 weeks" → 10), CLAUDE.md launch arguments, Active decisions (taste, pain).
- [ ] T12. **Verify:** `swift test`, both `xcodebuild test` schemes; device round with the watch alone (phone off or away): Settle → Stretch → Easy within the window; Stretch → 4+ days → next week's Settle; a 2-week break steps back; the phone's plan wins after sync; complaint slider in the check-in (4, 5–6 and 7+ paths); the week-6 test, passed and "not yet".

## Phase CI: coach insight on the new plan

Goal: the paid AI coach uses what the plans teach (tips, complaint score, volume before continuity) and makes finer proposals from the last weeks' progress, the runner's reports and the coach style slider (cautious ↔ adventurous), which may also set the plan's length. Free tier: the 10-week plan of Phase T, unchanged. Builds on Phase T, LAUNCH C2 (evals), C5 (AI steering) and Phase S ST6 / LAUNCH N5 (slider). Rule: the AI proposes, code checks against hard limits and falls back to the rule's session; nothing changes the plan from the model's reading of free text, only taps or code (Active decisions).

### Steps

- [ ] CI1. **Progress facts for the coach** (code, TDD): per recent week: sessions run, Easy taken or skipped, Stretch outcome, repeats and step-backs, complaint scores and effort (trend), hours between runs (J4), extended or shortened runs and walks. One compact block in the prompt; the model never computes them.
- [ ] CI2. **Tips from the beginner plans:** [docs/coach-tips.md](docs/coach-tips.md) as a compact prompt section (or bundled resource). When the runner reports experiences (heavy legs, out of breath, shins, missed week, wants to run daily, losing motivation), Steady picks a fitting tip and words it in its own voice; never diagnoses, names no brands or shops. Keep the file the single source; refresh it when sources change.
- [ ] CI3. **Complaint slider from the chat** (same table as T6): when the runner mentions a complaint anywhere in the chat (typed check-in answers, later messages), the model only detects it and the app shows the complaint-score slider card (T6); the runner's tap feeds the rule. A missed detection falls back to the check-in question. Evals: English and Dutch phrasings, mild vs. sharp, jokes and non-complaints.
- [ ] CI4. **Hard limits** in RunSteadyKit (TDD), derived from the plan's design: running part ≤ the runner's time budget (default 35 min, 45 with warm-up/cool-down), longest-run growth per step (about ×1.5 below 10 min, about +33 % above), weekly running growth, ≥ 48 h before a Settle or Stretch, no step up with complaint ≥ 3, never past the score table's step-back, an open injury note or after a gap. One validator for every AI proposal, with the rule's session as fallback (C5).
- [ ] CI5. **Finer AI proposals** (C5 on the new plan): from CI1's facts and the slider, the coach may propose a variant within the limits: an extra Settle, a half step, a longer or shorter walk, more volume before a longer run, skipping or keeping the Easy, a quick climb back from week 1 after a 7+ score while runs stay complaint-free, and when to test (week 5 adventurous, week 7 cautious, or an extra 20-min test). Uses the test results (passed easily, out of breath, not yet) and benchmark distances. Offered on a card (Use this / Keep mine), never applied automatically. Compare C5's options A (pick profiles/parameters) and B (write sessions) in the C2 harness.
- [ ] CI6. **Slider sets the plan length** (with ST6 / N5, paid only): generated in code from the 10-week base, validated by CI4. Cautious: about 12–14 weeks (planned consolidation weeks, as De Hardloopwinkel repeats weeks 3–4 and 7–9). Middle: 10 (the free plan). Adventurous: about 8 (steps merged, never past the limits). Also tunes the rule thresholds (Easy window, early step-up) and places the test (about halfway; adventurous may test earlier or add a 20-min test). Changing the slider mid-plan maps the runner to the matching week (by `level(of:)`).
- [ ] CI8. **Runner's rules as building blocks** (paid; code TDD in RunSteadyKit). The runner asks for a lasting change in their own words; the model only translates it into structured building blocks, code applies them after the rules pick the session (`level(of:)` judges the session before the change), CI4 checks the result and falls back to the plan's own session. A tap applies a rule ("Use from now on / Just this time"), the Plan tab lists active rules with Remove, rules sync to the watch like ST4 settings. Each rule has a scope, a lifetime and an apply order. Chosen over a fixed list of known rules (too narrow) and the model writing sessions (C5 option B: limits only, phone and watch can't recompute it). Catalogue, with what each block does, what's for later and what's left out: [docs/runner-rules.md](docs/runner-rules.md). First set: opening run, run order, Easy required, minimum walk, tests off, hold, two runs a week, time budget, goal from a distance; the rest of the catalogue after that; "Later" waits for a fast-run block type. Requests no block covers → "preference" note.
  Evals in CI7 (each example, combinations, a request that conflicts with a hard limit, one nothing covers).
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
