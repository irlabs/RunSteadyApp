# CLAUDE.md

Run Steady: iPhone + standalone Apple Watch app for run-walk progression. Product plan: [PLAN.md](PLAN.md).

## Stack
- Swift, SwiftUI (UIKit only where SwiftUI falls short)
- Targets: iOS 18+, watchOS 10+
- Persistence: SwiftData
- HealthKit (workout sessions, HR, GPS route), WatchConnectivity for phone ↔ watch
- LLM via external API, post-run check-in only

## Structure
- One Xcode project, iOS app target + watchOS app target
- Shared local Swift package for models and the schedule rule layer (no UI, no platform APIs) — used by both apps
- Watch app must work fully without the phone
- `server/`: Python 3.12 backend on Scaleway Functions (EU): coach proxy (LAUNCH C1) and check-in push relay (K3). Not part of the Xcode project. One public HTTP function `api` at https://api.runsteady.irlabs.nl (all routes), plus `push-cron`. Endpoints deny by default until auth (K3/A1) exists. See [server/README.md](server/README.md).
- `dashboard/`: costs and usage on Dirk's laptop only (TASKS Phase DA): Python (`uv`) + SQLite, hourly `launchd` job `nl.irlabs.runsteady.usage-collector`. `data/` is gitignored and has no other copy. See [dashboard/README.md](dashboard/README.md).
- `site/`: static website https://runsteady.irlabs.nl (landing, privacy, terms, support; waitlist posts to the API). Plain HTML/CSS, no build step. Hosted on the irlabs.nl Intention server; `.htaccess` maps `/privacy` to `privacy.html`.

## Rules
- Schedule/progression rules and hard safety limits are deterministic code in the shared package. The AI coach (paid tier) may propose the next session or rule settings, to fit the runner's preference (slider) and feedback; code always checks the proposal against the hard limits, and the rule's own session applies when the AI gives none or fails the check. How the AI steers (pick profiles/parameters vs write sessions) is still being designed (LAUNCH C5).
- Manual schedules always override automatic progression.
- One place decides (Phase RF): the phone's saved `PlanState`, moved one step per check-in by `FreeRules.swift`. No check-in, no move. The watch has no rules: `WatchPick` looks up its session in what the phone sent. A run is judged against the session the runner had, and days off are worked out when asked (`next(at:)`), never saved.
- Rules judge progress on what was run (actual segments, extra rounds, check-in), not on the planned schedule.
- Units always metric (km, min/km).
- UI strings in English.
- Never commit API keys or secrets. Keep them in a gitignored config file.

## Testing
- Swift Testing (`@Test`, `#expect`) for unit tests; XCTest only for UI tests.
- TDD where practical, always for the rule layer and other shared-package logic.

## Build & test
- Claude builds and runs tests via `xcodebuild` CLI.
- Shared package: `swift test` from the package directory.
- Golden set (CI10): the scenarios Dirk judged are in `docs/golden-set/scenarios.py`. Only modify the golden set (add, change or remove a scenario or an expected answer) with Dirk's explicit consent, given for that change. It is the spec: the rules get built to match it, so a change there changes the app's behaviour later, when the context is gone. A question or "maybe" from Dirk about the rules isn't consent: first answer it from the current rules; if a change would help, propose it, name the scenarios, limits and decisions it conflicts with, and wait for a yes. After a change to them or to the rules: `python3 docs/golden-set/check.py` rewrites `golden-set.json` (`today` = where the app's rules still differ), `build.py` also makes the PDF.
- Server (from `server/`, uv): `uv run pytest`, `uv run ruff check .`, local run `uv run scripts/serve.py [--port n]` (the one `api` function) (reads gitignored `server/.env`), deploy zip `scripts/package`. Don't add a `.python-version` (breaks the pyenv shim).
- App targets (each scheme also runs its XCUITest demo walkthrough):
  - `xcodebuild test -project RunSteady.xcodeproj -scheme RunSteady -derivedDataPath build/dd -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.3.1'`
  - `xcodebuild test -project RunSteady.xcodeproj -scheme RunSteadyWatch -derivedDataPath build/dd -destination 'platform=watchOS Simulator,id=18F51A38-41C5-454E-9F08-6A9A7326F0B1'` (Series 10 46mm, watchOS 11.2; by name, xcodebuild also matches the 11.1 one paired to an iPhone 16 Plus and gives up)
- Real devices (from repo root): `scripts/deploy` = `scripts/build` + `scripts/install` (phone via devicectl, then launch; iOS pushes the embedded watch app). The watch app installs automatically via the phone. `scripts/install-watch` = direct watch install with retries (rarely needed). Device ids in `scripts/_env.sh`, override in gitignored `scripts/local.env`.
- Versioning: marketing version in `VERSION`. Every build (Xcode GUI, `scripts/build`, tests) runs the "Stamp Version" phase (`scripts/stamp-version`): the watch app gets `VERSION` + build number `yymmdd.HHMMSS` = time of the newest change to the app sources, and the phone copies both from its embedded watch app. Same code → same number, also when the watch is installed from its own scheme; Today says "Watch app differs from this phone's build" otherwise. `MARKETING_VERSION`/`CURRENT_PROJECT_VERSION` in the project are overwritten. After `generate_project.py`, restore the Xcode-saved `RunSteadyWatch.xcscheme` (`git checkout` it). Watch reports its `AppVersion` to the phone; Today shows the status. Bump `SyncProtocol.current` (RunSteadyKit/AppVersion.swift) on breaking sync changes, and `minimumWatch` when the phone can't work with older watches (triggers "Watch app too old" alert).
- Diagnostics reports (DR): `server/scripts/reports pull [--env dev|prod|local] [--prune]` downloads and decrypts (private key in `~/.config/runsteady/`, never on the server) into gitignored `reports/`; then from `RunSteadyKit/`: `REPORTS_DIR=$PWD/../reports swift test --filter ReportReplayFiles` re-runs the rules on them. Each report holds the complete plan before and after the chat; code that changes a runner's plan must change `PlanState.plan` (`AppModel.trainingPlan` returns it). When `DiagnosticReport` changes: new fields optional, bump `currentSchema` only on breaking changes, and then `SCHEMA_VERSIONS` in `server/src/runsteady_server/reports/handler.py` first (the server refuses unknown versions). Bump `CoachPrompt.version` when the coach's prompt changes.
- Server logs (Cockpit, last 7 days, read only): `server/scripts/logs [regex] [--since 6h] [--function api|push-cron] [--all]`, e.g. `server/scripts/logs 'run=a009492c'` for one run (first 8 characters of its id). Crashed requests always show (`error route=…`, and a 500 in the web server's line). Answers we give on purpose (401, 503) don't: that line says 200 for them. Use this instead of asking Dirk for Grafana screenshots.
- Website: `scripts/deploy-site` rsyncs `site/` from the last commit (not the working tree) to `domains/runsteady.irlabs.nl/public_html/` over SSH (`p19231@s935.whserver.nl`; your IP must be on the Intention panel's SSH allowlist). Commit first.
- Project file is generated: `python3 Config/generate_project.py` (only needed when targets/build settings change; source folders are synchronized groups).
- Launch arguments: phone `-demoSeed YES` (in-memory sample history), `-demoOpenRun YES` (with demoSeed: as if the check-in notification was tapped), `-demoSameNext YES` (with demoSeed: the latest run, week 2's Settle, was cut short, so it comes again and the check-in ends with OK), `-demoOptionalEasy YES` (with demoSeed: Today shows the optional Easy and until when it counts), `-demoAhead YES` / `-demoBack YES` (with demoSeed: two strong / two far too short runs, the check-in offers to skip ahead / a week back), `-demoLate YES` (with demoSeed: the last two runs both await their check-in; the older one's, from History after the latest, changes nothing), `-demoGapDays <n>` (with demoSeed: the last run was n days ago; 90+ = "after such a long time"), `-demoTest YES` (with demoSeed: the latest run is week 6's test, awaiting its check-in; with `-demoTestShort YES` stopped after 10 minutes), `-demoInjury YES` (with demoSeed: an open injury note; a 1 closes it, a 2 repeats the session), `-demoReports YES` (with demoSeed: diagnostics reports for the seeded check-ins and a stand-in server; `-demoReportsReject <n>`: it refuses the nth report), `-scriptedCoach YES` (no AI calls, also with a key), `-seedHistory YES` (debug builds, real store when empty: weeks 1–2 done, plan at week 3); watch `-timeScale <n>` (fast-forward), `-demoStage <i> -demoSession <n>` (0-based week, session 1–3 = its role; with `-demoOptional YES` on an Easy: shown as optional, with `-demoGapDays <n>` too: the step ran n days ago, so after 3 days the Easy drops to next week's Settle), `-demoMix YES` (short manual mix with an exercise block), `-inMemory YES`, `-useHealthKit YES` (Simulator defaults to simulated sensors), `-fakeRunOnLaunch YES` (diagnostics fake run 5 s after launch), `-welcomeDone YES|NO` (skip or force the first-launch welcome + permission prompts), `-demoAge <n>` (heart rate zones without a date of birth), `-demoGapDays <n>` (pretend the last run was n days ago: "Welcome back" step-back).
- Hidden diagnostics (device checks, log): phone long-press the title on Today; watch long-press the tortoise. Device test steps: `docs/spike-test-instructions.md`.
- LLM coach: copy `RunSteady/Secrets.example.plist` to `Secrets.plist` (gitignored) and add the key; without it a scripted coach is used.
- Push relay (K3): the phone makes install credentials (Keychain), registers at https://api.runsteady.irlabs.nl and hands them to the watch with the plan; the watch reports run ends. Other relay: optional gitignored `Shared/RelayConfig.plist` (copy the `.example`). Device test: `docs/k3-push-relay-test.md`.

## Workflow
- Keep overhead low. No GitHub issues needed.
- Track plan and subtasks in Markdown files (e.g. `TASKS.md` checklist), not in a tracker.
- `TASKS.md` stays small: open tasks, "Active decisions", and a one-line Done list. `TASKS-ARCHIVE.md` holds the full original text of finished tasks and superseded decisions; read it only when needed (grep by task ID).
- When a task is done: move its full entry, unchanged, to the matching phase heading in `TASKS-ARCHIVE.md`, and leave a one-liner under Done in `TASKS.md` (`- [x] F2. **Title** short what. Done YYYY-MM-DD`). When a whole phase is done, move its intro and decisions too, keeping only decisions you'd get wrong without (one line + why) under Active decisions. Superseded decisions go to the archive.
- New task IDs must not reuse an ID from either file.
