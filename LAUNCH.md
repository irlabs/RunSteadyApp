# Launch

What has to happen before Run Steady goes live for real, paying users. Development steps stay in [TASKS.md](TASKS.md); this file covers the high-level, business and organisational work. Items marked *(verify)* are assumptions to check, not facts.

## Order

1. Developer account and entity decision (O1, O2).
2. Coach proxy, API key out of the app (C1; TASKS Phase PX), then the cost dashboard (TASKS Phase DA). The check-in push relay (K2–K4) goes on the same backend.
3. SwiftData schema versioning (E1).
4. External TestFlight for a full 10 weeks (B1). In parallel: onboarding, subscription, eval harness, legal docs, website.
5. App Store submission (S1–S6).

## Organisation

- [x] O1. **Individual or company?** Decide before enrolling. Under the EU Digital Services Act, traders' address, phone and email are shown publicly on the EU App Store. A company (KvK) also keeps the seller name separate from a personal name.
- [x] O2. **Apple Developer Program** (€99/year). Enrolled as Organization "I R Labs" (eenmanszaak, matches KvK and D-U-N-S 402295179). Team ID `C9RNNUMNBG`, vendor 80110735. Free Apps Agreement active.
- [ ] O2b. **Paid Apps Agreement** (status "Pending User Info"). Blocks paid features only, not a free launch.
  - [ ] **Tax forms**: App Store Connect only offers W-8BEN-E and the "Certificate of Foreign Status" (entity forms). An eenmanszaak should probably file **W-8BEN** as an individual *(verify)*. Asked Apple Finance (Tax → Tax information submissions) on 2026-12-01 to enable W-8BEN. Don't submit the entity forms meanwhile: they lock after submit.
  - [ ] **Bank account** (ING) processing. Apple asks for "Account Holder Type": Individual or Organization, keep it consistent with the tax form.
  - [ ] **Address change** (proof uploaded ~2026-11-29, account still shows the old de Wittenstraat address) and **name verification** (KvK extract). No reply after 24 h; asked Membership and Account (Other questions) on 2026-12-01. Still no reply on 2026-12-09: request a **phone call** via Contact Us (same topic) and ask about both uploads and the tax question together.
  - [ ] **Organization vs Individual**: keep the Organization membership. Switching to Individual is reportedly not possible (only Individual → Organization is documented; forum threads 702447, 774963 quote Apple saying no). The only workaround is a new Individual membership (another €99, app transfer). The Organization type also gives "I R Labs" as seller name (O1). Only if Apple says the type is the blocker: ask for a refund or transfer of the €99. The EU 14-day withdrawal right may run until ~2026-12-11 *(verify whether Apple applies it)*.
  - [ ] Ask the accountant: W-8BEN and treaty (Article 12, royalties, 0% *(verify)*), BTW reverse charge on Apple's commission invoices, KOR.
- [ ] O2c. **DSA trader status** (App Store Connect → Business). Address, phone and email become public on the EU App Store. Do it after the address change; consider a business phone and email.
- [ ] O3. **App Store Small Business Program**: 15% commission instead of 30%. Apply once the Paid Apps Agreement is active *(verify)*.
- [x] O4. **Name check**: App Store record "Run Steady" created (bundle ID `nl.irlabs.runsteady`, primary language English (U.K.)). Trademark search 2026-12-01: nothing in BOIP; only non-exact, unrelated matches in TMview.
- [ ] O5. **Domain + support email** (also needed for the website and App Store URLs). Decided 2026-12-13: stays under irlabs.nl (DNS at Intention). `runsteady.irlabs.nl` = static site on the existing irlabs host (87.239.9.35, Let's Encrypt there); `api.runsteady.irlabs.nl` = CNAME to one public Scaleway `api` function (coach proxy + push relay merged; custom domain is per function), TLS by Scaleway. Waitlist (W2) = `POST /waitlist` on that API, stored in the Serverless SQL DB.
  - [x] DNS: explicit A/AAAA for `runsteady` (the `*` wildcard stops covering it once `api.runsteady` exists).
  - [x] Subdomain in the Intention panel; covered by the `*.irlabs.nl` Let's Encrypt cert. Web root `p19231@s935.whserver.nl:domains/runsteady.irlabs.nl/public_html/` (SSH + rsync, IP allowlist in the panel; same as `~/Projects/IRLabsite/scripts/deploy.sh`).
  - [x] Merge functions into `api`; `deploy/deploy` binds `API_HOSTNAME` (2026-12-13).
  - [x] Deploy, CNAME `api.runsteady` in Intention, rerun to bind (steps in server/deploy/README.md). Done 2026-12-13: /health 200, POST /coach 401.
  - [ ] Support email address.
- [ ] O6. **China mainland**: exclude in Pricing and Availability (the AI coach would need an AIGC filing and a security assessment there).

## Coach model and harness

- [ ] C1. **Proxy backend** hosted in the EU. The API key lives only there; `Secrets.plist` in the app bundle can be extracted, so it must be gone before any external TestFlight. Logs leave out message content. Monitoring and cost alerts. **Steps: TASKS Phase PX** (2026-12-22): minimal version before CI, with an allowlist of testers; A1, A2 and C3 follow. Built 2026-12-23 (v0.8.11), on dev since 2026-12-24; after the device round, revoke the old key, which older builds still hold.
- [ ] C2. **Eval harness first**, before switching models: a scenario set (sore knee, long gap, step-back, early step-up, off-topic question, prompt injection, Dutch input, rude user, very long input). Run it on every prompt or model change; grade some answers in code and some with a model. No fine-tuning. First version: TASKS CI11 (runs with the proxy's own code, gives score and cost per version).
- [ ] C3. **EU-hosted model.** Compare with C2: Claude via Bedrock or Vertex in an EU region (keeps current prompts; which models are available there *(verify)*), Mistral (EU company), others. Data processing agreement and zero data retention if offered. The proxy keeps the provider swappable (TASKS PX5). Decide before the first external tester, together with L2: from then on other people's health data goes to the provider.
- [ ] C4. **Prompt hardening**: keep the coach on topic, never diagnose, refer to a physio or doctor on pain. The schedule stays safe because code checks every AI proposal against hard limits (C5).
- [ ] C5. **AI steering** (design + experiment). Goal: the coach picks the best next step for this runner now, from feedback, run data (overruns, extra walking, effort, put-off step-ups) and the slider. Options: A) AI picks rule profiles/parameters; B) AI writes the next session from established practice. Either way code validates against hard limits in RunSteadyKit (max step-up, pain/gap never step up) and falls back to the rule's session. The slot for it exists since Phase RF: a `Proposal` (who proposed, the session to run and the plan session it stands in for). Compare A vs B in the C2 harness (add scenarios: always doing more, "very easy" ratings, sore + adventurous).

## Abuse and cost safeguards

- [ ] A1. **App Attest** in the proxy: only real installs of the app can call it. When: before external TestFlight; it then replaces the allowlist (TASKS PX2) on prod. Attach it to the coach id. Doesn't work in the Simulator: keep the allowlist on dev.
- [ ] A2. **Entitlement check** in the proxy: verify the StoreKit signed transaction (App Store Server API). App Attest alone doesn't prove the user pays. Together they make user accounts unnecessary. When: at the paid launch; TestFlight testers don't pay for the coach.
- [ ] A3. **Limits**: monthly token cap per user (fair use), max message length, max turns per check-in, rate limit, global kill switch that falls back to the scripted coach. Built in TASKS PX4: a daily cap for everyone, a daily limit per coach id, message limits, off switch. Still to do here: the fair-use limit per month, once the price is known.
- [ ] A4. **Measure cost** per check-in from real token logs before setting the price. Measured by TASKS PX3 (call log) and Phase DA (dashboard). Placeholder target until then: at most €1 AI cost per runner per month.
- [ ] A5. **Relay rate limits, sized for the beta** (K3b, `server/src/runsteady_server/ratelimit.py`): per hour 60 requests per install, 200 new installs and 1000 run pushes (the last two across all users). Guesses, far above beta use, not derived from cost. Before the public launch, check Cockpit for `rate-limit` lines and real traffic, and raise the global caps: a launch-day spike could exceed 200 new installs an hour, and a refused run upload means no push for that run.
- [ ] A6. **Give the coach its own function?** Now coach and push relay share `api`, at most 5 instances, one request each (TASKS PX9). Split when the logs show run uploads waiting while coach calls run, and decide it anyway before a public launch with many paying runners. Try a higher `max-scale` in `server/deploy/deploy` first. Gains: run uploads always have room, a coach crash can't touch the relay, the Claude and APNs keys are kept apart. Needs a second hostname (a custom domain binds to one function), so DNS, a certificate and a second address in the app; `/coach` stays on `api` for a while for older app versions.

## Check-in notification and reminder

Goal: the phone announces the check-in (with sound) as soon as the watch is back in reach, not at the first unlock, and reminds once on the same day if it's forgotten. Today (H12): WatchConnectivity and HealthKit both hold the run until the phone is unlocked, and the watch app is suspended by the time it's back in reach, so nothing on the devices can do it. An APNs alert push is shown by iOS itself, locked or not, without waking the app, so it gets around the hold. Needs a server; it fits on the C1 backend. Decisions and steps: [TASKS.md](TASKS.md) Phase K.

- [ ] K1. **Local reminder** (no server; could go into TASKS earlier). When the phone posts the check-in notification, also schedule one reminder about 2 h later (`UNTimeIntervalNotificationTrigger`, id `reminder-<run id>`), same day only (not late in the evening). Remove it when the check-in answers are saved. It fires while locked. Doesn't make the first notification earlier, and doesn't exist if the phone isn't unlocked within the 2 h (K3 covers that).
- [ ] K2. **Spike: watch → server while suspended.** At run end (app still in front) the watch starts a background `URLSession` upload: install id, run id, end time. The system sends it whenever the watch gets a network: known Wi-Fi, the phone's connection over Bluetooth, or cellular. Measure on the Series 5, phone locked: delay after coming back in reach; whether the locked phone proxies the watch's traffic *(verify)*; how watchOS schedules background transfers of a suspended app *(verify, may be minutes)*. Go/no-go for K3.
- [ ] K3. **Push relay** on the C1 backend (EU, serverless). The phone registers its APNs device token with an install id and secret; the watch gets them via application context. On "run ended" from the watch: an alert push to the phone (same text as the local one, `apns-collapse-id` = run id), and one reminder push 2 h later unless the phone has reported the check-in done (needs a delayed job: pick with C1). APNs auth key (.p8) only on the server. Endpoint protected (install secret, App Attest A1, rate limit) so nobody can push to other phones. Server down: today's behaviour (local, on unlock).
- [ ] K4. **No double notification.** When the phone gets the run itself (unlocked, or in reach with the watch app open), it posts its own and the push arrives too. Options to compare in K3: the phone reports "received" to the server first and the server skips the push (race); the phone replaces the push's notification by removing it and posting its own *(verify that a remote notification's identifier can be matched)*; or the push becomes the only notification when the server is reachable. A Notification Service Extension can't drop a push without Apple's filtering entitlement *(verify)*.
- [ ] K5. **Privacy and limits.** The server gets ids and an end time only, no health data; deleted after a day. Covered in the privacy policy and labels (L1, L6). A cellular watch uploads right at run end, so the push sounds on a phone at home while the runner is still out (acceptable: it's waiting when they're back). APNs delivery is best-effort.

## Subscription

- [ ] P1. **StoreKit 2** subscription: yearly + monthly, free trial (introductory offer). Prefer this over token packs; they're confusing for users.
- [ ] P2. **Paywall** placement: the core (rules, watch app, scripted check-in) stays free; the AI coach is the paid part. Place for it: the sheet behind "More…" in the check-in without the coach (`RunSteady/CoachInfoSheet.swift`, `availability`; Dirk 2026-12-24).
- [ ] P3. **Restore purchases**, handle expired, billing-retry and refunded states.
- [ ] P4. **Free tier check**: injury notes from free text come only from the AI. Make sure the tap-based complaint score alone keeps the free plan careful (3 or more opens an injury note). The check-in without free text, with "Something hurts" and "It's over" buttons after the wrap-up: built in TASKS PX8.

## Onboarding

- [ ] N1. **Welcome flow** on the phone: what Steady is, then the permission prompts (Health, notifications) with a reason before each. The watch flow exists (F1).
- [ ] N2. **Health screening + disclaimer**: a short PAR-Q-style check ("heart condition, chest pain, dizziness? → see a doctor first"); "not medical advice".
- [ ] N3. **Starting level**: "Do you already run?" → place in a week. Reuse `ProgressionPlan.position(of:)` and `PlanState(at:)`. After 3 months off the phone already greets ("Nice to see you back after such a long time!", Phase RF); its "Find my level" button comes with this step. Starts gently, even for experienced runners. Option for "Yes, a bit" / "Not sure": a **placement run** on the watch, like Galloway's one-mile test but by time and at talk pace (never a race): warm-up, then run as long as it stays comfortable, up to 15 min, with a walk cue whenever the runner wants. The longest comfortable run (and the complaint score after it) picks the start week on the 10-week plan (Phase T): the week whose Settle fits it, one week lower to start gently. Skippable ("Start at week 1"); never above week 6 (the test). Also offered later as "Find my level" (returning runners, CI8 start level). Works watch-only. TDD for the mapping in RunSteadyKit.
- [ ] N4. **Heart rate zones**: age or date of birth, optional manual max HR.
- [ ] N5. **Coach style slider** (7 steps, Cautious ↔ Yolo; what each step changes: TASKS CI4). Paid tier only (with the coach): sets the runner's preference, and the coach steers within it (C5). Free tier: fixed middle profile, no slider; it must be as safe as a cautious default for beginners. "Adventurous" may offer occasional harder sessions or segments as a card (like the free tier's "Skip ahead", Phase RF), never applied automatically; the safety net still applies. Design in an interview first.
- [ ] N6. **AI consent** step (see L3), skipped for users without a subscription.

## Legal and privacy

Not legal advice; get the medical-device question (L4) checked by someone who knows it.

- [ ] L1. **Privacy policy** and **terms of use** at a URL (subscriptions need terms; Apple's standard EULA may do *(verify)*). Include the push relay (K5): per install a random id, a hash of its secret, the APNs token and environment (deleted after 90 days without use); per run its id, end time, reminder time and app version (deleted a day later); usage counts per hour and app version (runs, pushes, reminders, limits, errors), without ids, kept 400 days; logs with shortened ids and times. EU (Scaleway, Paris). Include diagnostics reports (TASKS Phase DR, opt-in): per check-in the settings, device model/OS, the run, the plan and injury notes before/after, the whole check-in chat and 4 weeks of run history, under a random reporter id, encrypted, kept 180 days; turning it on also sends the last 3 weeks; turning it off deletes them. Include the coach proxy (TASKS PX): a random coach id with a hash of its secret (deleted after 90 days without use), for testers a note of who has that id (until removed), and per call the time, a random check-in id, purpose, model, tokens, cost, duration and app version (never the text), deleted after 90 days. The run's facts, open notes and the chat pass through our server to the model provider (Anthropic, US, until C3); our server doesn't keep them, what the provider keeps is C3/L2's question. "Delete my data" must cover the coach id too.
- [ ] L2. **GDPR**: health data is a special category → explicit consent, data minimisation, data deletion (and export) for the coach data on the proxy side, processing agreement with the model provider.
- [ ] L3. **App Store 5.1.2**: clearly disclose and get explicit permission before sending personal data to a third-party AI (added in late 2025, I believe *(verify)*). **5.1.3**: HealthKit data never for ads, not stored in iCloud.
- [ ] L4. **EU medical device rules (MDR)**: position as fitness/wellness, not medical. Check the wording around pain and injury.
- [ ] L5. **EU AI Act transparency**: make clear the Steady chat is an AI.
- [ ] L6. **App privacy labels** in App Store Connect, matching what the proxy actually stores. Push relay (K5): device id (install id, APNs token) and usage data (run end times; counts per hour and app version without ids, TASKS DA3), for app functionality, not linked to identity, no tracking *(verify the categories)*. Coach proxy (TASKS PX): device id (coach id) and usage data (calls, cost), plus health and fitness data and the chat text, which go to the model provider for every answer; the testers' allowlist links a coach id to a person *(verify how Apple wants data that passes through declared)*.

## Engineering before 1.0

- [ ] E1. **SwiftData `VersionedSchema` + migration plan** for phone and watch stores. After launch, a schema change without one can lose users' history.
- [ ] E2. **Crash reporting** via Xcode Organizer and MetricKit (no third-party SDK keeps the privacy labels simple).
- [ ] E3. **Fresh-install test** on device (R1 skipped a and b).
- [ ] E4. **Accessibility pass**: Dynamic Type, VoiceOver on phone and watch, contrast (see D1, D9 in TASKS).
- [ ] E5. **In-app feedback** (mail link with app version and, optionally, the diagnostics log).
- [ ] E6. **Demo mode reachable in the app** for App Review (launch arguments like `-demoSeed` aren't available to reviewers).
- [ ] E7. **Remove the dev build-matching** before the TestFlight/App Store builds. Today: `scripts/stamp-version` gives both apps build `yymmdd.HHMMSS` = newest source change (same code → same number), and Today shows "Watch app differs from this phone's build" (`RunSteady/TodayView.swift`). That was for side-loading the watch separately; updating the watch through the phone app now works well (Series 11, watchOS 27, paid developer account). For release: a normal increasing build number per upload (App Store Connect refuses a reused one, which "same code → same number" can cause), drop the "differs" notice. Keep the `SyncProtocol` / `minimumWatch` "Watch app too old" check (a watch can still lag behind a phone update). Update CLAUDE.md "Versioning".

## Beta

- [ ] B1. **External TestFlight** with about 10–20 real beginners for the **full 10 weeks**: gap, structural-walking and early-step-up rules only show up over weeks. Needs Beta App Review, C1 and the prod relay (TASKS K3f: `runsteady-prod`, hostname moved from dev) first. Start as early as possible. Needs a visible "Diagnostics reports" switch first (TASKS ST3, or a minimal Privacy row; Phase DR).
- [ ] B2. **Recruit testers** via the website waitlist (W2) and personal network.
- [ ] B3. **Review coach transcripts** from testers (with consent) and add bad cases to the C2 scenario set: via diagnostics reports (TASKS Phase DR, `server/scripts/reports pull`).

## Website and marketing

- [ ] W1. **One-page site** (`site/`, placeholder; deploy `scripts/deploy-site`): what Run Steady is, screenshots, App Store link. Also hosts the privacy policy, terms and support page.
- [ ] W2. **Waitlist** form (privacy-friendly) for TestFlight testers and the launch.
- [ ] W3. **LinkedIn post**.
- [ ] W4. Short video of the watch timer and the check-in.
- [ ] W5. **Featuring nomination** in App Store Connect.
- [ ] W6. Physios, running clubs and beginner-running communities.

## App Store submission

- [ ] S1. App icon, name, subtitle, description, keywords.
- [ ] S2. Screenshots for iPhone **and** Apple Watch.
- [ ] S3. Age rating questionnaire.
- [ ] S4. Privacy labels (L6), privacy policy URL, support URL.
- [ ] S5. Subscription products, their review screenshot and description.
- [ ] S6. Review notes: how to reach the demo mode (E6), that the watch app works standalone, what the coach does.
