# Run-Walk App Plan

Run Steady is an iPhone and Apple Watch app for a slow, steady run-walk progression, built around a standalone watch app and a phone app for planning, history and check-ins. A tortoise serves as its avatar and mascot, standing for slow, steady progress.

## Goals

- Build up gently to a steady 5 km, maybe 10 km later. No marathon ambitions.
- Avoid the pattern of progressing too fast and getting knee or muscle trouble.
- Base the default progression on established run-walk practice, suited to a 50-year-old.
- The user is always in control: manual schedules override automatic ones.

## Default progression and gap handling

Schedule recommendations follow common run-walk practice for beginners: small, gradual steps up from short run intervals, three sessions a week with rest days, building towards 30 minutes of continuous running (about 5K) in ten weeks. Each session has a job: a Settle (last week's step as even repeats), a Stretch (this week's step) and a lighter, optional Easy. Week 6 has a 15-minute test instead of a Stretch; week 10 ends with the 30-minute goal run. The running part of a session stays at 35 minutes or less. A 10K would be a later phase.

After a Stretch, a run started within 3 days is the Easy; a later run starts next week by itself (no skip button). The plan only moves on after the check-in. A session is done at 90 % of its running minutes and of its longest run; else it comes again. Twice in a row under two thirds of both, the app offers a week back; twice in a row as much as next week's Stretch, it offers to skip ahead. After 6 days without a run the last session comes again, from 12 days on the plan goes one week back per 12 days. After each run the check-in asks for a complaint score (1–10: pain, stiffness, tiredness, anything that holds you back): 3 goes back to this week's Settle, 4 to the Easy of a week earlier, 5–6 two weeks earlier, 7 or more back to week 1 (milder after an Easy). The rules run on the phone only; the watch gets the next session with what days off change about it, and stays on the session it ran until the phone has the check-in. Runs on the runner's own schedule count on the plan too: a good one like a plan run, a shorter one changes nothing. Exact rules: TASKS.md, Phase RF.

## Watch app (fully standalone, no phone needed)

- Behaves like a timer app, not an automatic sequencer.
- When a segment's target time is up, it gives haptic and sound feedback, then keeps counting past the target until the user taps next segment. Only then does the next segment start counting.
- Actions: next segment (main action), pause and finish workout. No separate add-a-round action; continuing is just tapping next.
- Live round counter, for example round 3 of 5, with extra rounds counted as they happen.
- Every session includes a warm-up and cool-down, editable per schedule, with the same timer behaviour, and an extra action to start the run, if I feel I warmed-up enough.
- Tracks heart rate and GPS route in a proper HealthKit workout session, and saves the workout to Apple Health at the end, which also avoids Apple's exercise prompts.
- Pace in minutes per kilometre is always shown on screen.
- A toggle on the watch enables or disables a spoken announcement every kilometre, giving pace and total distance so far.
- Plays the user's own audio while running. When a cue fires, the audio dips in volume rather than muting, then recovers after the tap.
- Stores the schedule and finished sessions locally, since the phone stays at home.

## Phone app

- Schedule editor: full manual control, for example exactly 3 minutes walking and 1 minute running, with repeats, warm-up and cool-down. Manual schedules always override the automatic progression.
- After a run, the app suggests the next schedule, which the user can accept or ignore.
- Session history, including actual segment durations and overruns.
- Post-run check-in on the phone: how did it go, was it comfortable, any complaints (1–10). After the week-6 test and the goal run: ran it whole, the talk test, complaints; the test's distance is kept as a benchmark. Answers are logged.
- When the watch comes back in range of the phone, the phone sends a notification prompting the check-in. The ping may arrive slightly after reconnecting.

## How the language model fits in

- Call an existing language model through an API, with no training needed.
- The model handles the check-in conversation and explains suggestions.
- Schedule rules and hard safety limits stay deterministic in code: a rule layer decides whether to hold, repeat or step back, based on logged answers and gaps.
- With the AI coach (paid), the model also steers: it proposes the next step that fits this runner now (e.g. step up sooner when runs keep going long and feel very easy, go gentler on soreness, extra walking or repeatedly put-off step-ups). Code checks every proposal against the hard limits. Free tier: one fixed middle profile, no slider, no steering.
- Check-in happens after the run only, not during it.

## Open items for later

- 10K phase (the 5K table is in TASKS-ARCHIVE.md, Phase T).
- Data sync design between watch and phone, and how schedules reach the watch.
- Which language model and how its conversation data is handled.
