# Run-Walk App Plan

Run Steady is an iPhone and Apple Watch app for a slow, steady run-walk progression, built around a standalone watch app and a phone app for planning, history and check-ins. A tortoise serves as its avatar and mascot, standing for slow, steady progress.

## Goals

- Build up gently to a steady 5 km, maybe 10 km later. No marathon ambitions.
- Avoid the pattern of progressing too fast and getting knee or muscle trouble.
- Base the default progression on established run-walk practice, suited to a 50-year-old.
- The user is always in control: manual schedules override automatic ones.

## Default progression and gap handling

Schedule recommendations follow common run-walk practice for beginners: small, gradual steps up from short run intervals, three sessions a week with rest days, building towards 30 minutes of continuous running (about 5K) in ten weeks. Each session has a job: a Settle (last week's step as even repeats), a Stretch (this week's step) and a lighter, optional Easy. Week 6 has a 15-minute test instead of a Stretch; week 10 ends with the 30-minute goal run. The running part of a session stays at 35 minutes or less. A 10K would be a later phase.

After a Stretch, a run started within 3 days is the Easy; a later run starts next week by itself (no skip button). After missed sessions or a longer break, the app repeats or steps back to an easier session (6, 12 and 24 days), again following common practice. After each run the check-in asks for a complaint score (1–10: pain, stiffness, tiredness, anything that holds you back): 3 repeats the session, 4 or more goes back to an easier week's Easy, 7 or more back to week 1. The watch follows the plan on its own, with the same rules; the phone's plan wins once it syncs, since it has the check-ins. Runs on the runner's own schedule count on the plan too, judged on what was run: one that matches or beats the next session counts as it, and when two of the last three reach further, the plan catches up, at most one week at a time.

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
- Exact step-back rules by gap length and by reported discomfort.
- Data sync design between watch and phone, and how schedules reach the watch.
- Which language model and how its conversation data is handled.
