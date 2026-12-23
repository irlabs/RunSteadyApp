# Runner's rules: building blocks

Catalogue of the lasting changes a runner may want to make to their plan, as building blocks for the AI coach (TASKS.md, Phase CI, CI8). Collected 2026-12-18 from the five Dutch beginner plans ([beginner-plans-compared.html](beginner-plans-compared.html), tips in [coach-tips.md](coach-tips.md)) and common 0-to-5K guides (sources at the end).

## How a rule works

- The runner asks in their own words. The model only translates the request into one of the building blocks below, with its parameters. It never writes sessions.
- Nothing applies without a tap: a card "Use from now on / Just this time", then Steady confirms. The Plan tab lists the active rules with Remove.
- Code applies the blocks after the progression rules pick the session. `position(of:)` judges the session before the change, so a rule never moves the runner's place on the plan. CI4 checks the result; a combination that fails CI4 falls back to the plan's own session.
- The phone applies them; the watch has no rules and gets the resulting session (Phase RF).
- A request no block covers: Steady says it can't change that yet and saves a "preference" note. Those notes show which block to add next.

Every rule has:

- **Scope:** every session, or one role (Settle, Stretch, Easy).
- **Lifetime:** just this time, for a while ("for 2 weeks", "until my knee is better", expiring like injury notes after about 3 weeks without a mention), or until removed.
- **Order** in which code applies the rules: careful rules first, then shape rules, then the CI4 check. That settles conflicts, e.g. an opening run together with "longest run first", or "split runs" on a test.

Kinds of building block:

| Kind | Allowed | Free tier? |
|---|---|---|
| Shape: same load, different look | always | could be plain toggles in the Plan tab |
| Careful: easier or more rest | always (more careful, never less) | could be plain toggles |
| Bolder: harder or faster | only within CI4's hard limits, through the coach style slider | paid |
| Time | always when it makes the plan easier; a larger budget only within CI4 | could be a setting |
| Goal | AI proposes, code checks | paid |

## Shape: same load, different look

| Runner says | Block | What code does |
|---|---|---|
| "Can you always start with a 5-minute run?" | **Opening run** | Opener + the session's walk, the same minutes off the end (total running unchanged). Later runs stay ≥ 5 min: a shorter tail is spread over the other runs in half minutes, never onto a unique longest run. Test and goal: opener + walk, then the non-stop run whole. Sessions whose longest run is < 5 min are unchanged (no hidden step up). Result per session: section "Opening run" in [beginner-plans-compared.html](beginner-plans-compared.html). |
| "I'd rather end with the long one" / "get the long one done first" | **Run order** | Reorders the runs: longest first, longest last, or a pyramid (as Isala does). Total running and longest run unchanged. |
| "Can I finish with a run, not a walk?" | **Closing run** | The mirror of the opening run, at the end of the session. |
| "An exercise block in the middle" (e.g. running to the gym and back) | **Block at a position** | An `.exercise(target:)` block inserted, running split around it, total running unchanged. |
| "Some squats or drills before I start" | **Exercise block at the start or end** | Fixed positions for the same block. Strength work about twice a week is part of most 0-to-5K plans. |

## Careful: easier or more rest

| Runner says | Block | What code does |
|---|---|---|
| "I always want to run the Easy" | **Easy required** | The Easy is no longer skipped; after the 3-day window it still comes first and next week waits. |
| "I need longer walks" | **Minimum walk** | Every walk at least n min. Galloway sets the run-walk ratio per runner. |
| "Break up the long runs" | **Split runs** | A run over n min becomes two halves with a 1-min walk. Never on the Stretch or the test, or the plan stops progressing. |
| "I need two rest days" | **More rest** | Raises J4's 44 h minimum between runs (e.g. to 68 h). Older runners need more recovery. |
| "I don't like the steps back" | **Step-back size** | Softer (repeat or half step instead of a week back) within limits. The step-backs after complaint 4+ and long gaps are hard limits and stay; Steady explains why. |
| "No tests, they stress me out" | **Tests off** | The week-6 test becomes a normal Stretch. The goal run stays the goal. |
| "Keep me at this week for a while" | **Hold** | No step up until the runner releases it, like De Hardloopwinkel's planned repeat weeks. |
| "I'm on holiday for 2 weeks" | **Announced break** | A break with a length, not a date: the gap rules know it's coming and Steady doesn't nag. Optional shorter sessions while away. |
| "Keep my heart rate under 150" | **Heart rate ceiling** | During the run: a walk cue when heart rate is above the ceiling. The plan stays the same; uses the existing heart rate zones. |
| "Only twice a week" | **Two runs a week** | The Easy is always skipped. Isala and Run2Day treat 2 a week as enough at the start; Isala's 30 trainings then take 10–15 weeks. |

## Bolder: only within the hard limits

| Runner says | Block | Notes |
|---|---|---|
| "I want continuous gradual progress" | **Plan shape: steady ramp** | Generated in code from the same start, goal and limits as CI6's lengths, with a small step every session instead of Settle-Stretch-Easy. |
| "Shorter walks please" | **Maximum walk** | A step up: `position(of:)` must count it. |
| "I can already run 10 minutes" | **Start level** | Planned in LAUNCH N3 (starting level, with a placement run on the watch, like Galloway's one-mile test but by time). This block lets the coach offer N3's "Find my level" later, e.g. to a returning runner. Runner's World starts at 4 × 5 min. |
| "I want to run 4 times a week" | **Extra day** | The 44 h minimum allows about 3.5 runs a week, so a 4th day becomes a walk, strength or another sport, not a run. |
| "I'm getting back into it" | **Returning runner** | Moves faster through the early weeks if history shows a previous level. One source: rebuild over about as many weeks as the break lasted. |

## Time

| Runner says | Block | What code does |
|---|---|---|
| "I only have 30 minutes" | **Time budget** | Lowers CI4's 35-min running limit for every session. Fewer minutes per session means more weeks, so this ties into CI6. Probably the most common request. |
| "Skip the warm-up, I do my own" | **Shorter warm-up** | ST5 already sets its length. No source advises skipping it: keep a minimum (e.g. 3 min), or let exercises replace the walk. |
| "I cycle / swim on Wednesdays" | **Other sports** | Read from HealthKit. A hard workout the day before holds the step-up, as J4 does for runs. No calendar: it goes by what HealthKit recorded. |

## Goal

| Runner says | Block | Notes |
|---|---|---|
| "20 minutes is enough for me" | **Smaller goal** | Ends the plan at an earlier week, then maintenance. |
| "I want to run 5 km, not 30 min" | **Goal from a distance** | The plan stays in minutes. The coach answers with the runner's pace: "Based on your current pace, I think you'd need about xx minutes to run 5 km without stopping. Shall I change your goal from 30 to xx minutes?" A tap changes the goal duration (smaller or larger goal, within CI4). Many beginners need 35–45 min for 5 km. |

## Later: needs a difference between an easy run and a fast run

The app has no "faster" block type yet. These wait until it has one.

| Runner says | Block | Notes |
|---|---|---|
| "Short faster bits at the end" | **Strides** | 4 × 20 s faster at the end. Only from about week 8 or after the goal; the sources add speed work only once easy runs feel easy. |
| "What after the goal?" | **Next goal** | The "after Couch to 5K" guides advise picking the next goal before the last week: keep three easy runs a week, a faster 5K, or a 10K. |

## Left out (decided 2026-12-18)

- **Budget per weekday and run days:** no calendar in the app for now.
- **Goal as a distance in the UI:** turning all interval screens into distance would be too much. Covered by "Goal from a distance" above.
- **No walk breaks:** Run Steady is for run-walk intervals. Someone who doesn't need them is better off with another app.

## Sources

- The five Dutch plans: see the footer of [beginner-plans-compared.html](beginner-plans-compared.html).
- [NHS Couch to 5K plan](https://www.nhs.uk/better-health/get-active/get-running-with-couch-to-5k/couch-to-5k-running-plan)
- [Marathon Handbook: running for time](https://marathonhandbook.com/running-for-time/)
- [REI 5K plan](https://www.rei.com/learn/expert-advice/road-running-5k-training-plan.html)
- [Nuffield Health 5K plan](https://www.nuffieldhealth.com/article/5k)
- [RunnersConnect: Galloway run-walk-run](https://runnersconnect.net/galloway-run-walk-run/)
- [Fleet Feet: run-walk method](https://www.fleetfeet.com/blog/how-to-use-the-run-walk-method)
- [Runna: adjusting your schedule](https://support.runna.com/en/articles/6206024-adjusting-your-running-schedule)
- [the5krunner: Garmin Coach](https://the5krunner.com/garmin-features/training/garmin-coach/)
- [Active: what comes after Couch to 5K](https://www.active.com/running/articles/what-comes-after-couch-to-5k)
- [TrainingPeaks 5K bridge plan](https://www.trainingpeaks.com/training-plans/running/5km/tp-615238/5k-beginner-bridge-plan)
- [RunnersConnect: 5 keys for beginners](https://runnersconnect.net/5-keys-for-all-beginner-runners/)
- [Healthline: running as an older adult](https://www.healthline.com/health/tips-for-running-as-an-older-adult)
- [REI: start running again](https://www.rei.com/learn/expert-advice/how-to-start-running-again.html)
