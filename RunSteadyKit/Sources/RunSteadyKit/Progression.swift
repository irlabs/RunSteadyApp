import Foundation

/// What a session is for in its week (Phase T). Each week has three: Settle, Stretch, Easy; week 6 has the
/// test instead of a Stretch, week 10 ends with the goal run.
public enum SessionRole: String, Codable, Sendable, CaseIterable {
    /// Familiar: last week's step as even repeats.
    case settle
    /// This week's step: a longer run, more running or shorter walks.
    case stretch
    /// Lighter and optional, last in the week (week 10: before the goal run).
    case easy
    /// Week 6: 15 minutes non-stop and nothing else.
    case test
    /// Week 10: 30 minutes non-stop, the final test.
    case goal
    /// Built by code when the step-up was kept off twice (T7): next week's Stretch, its longest run halfway.
    case halfStep

    public var title: String {
        switch self {
        case .settle: "Settle"
        case .stretch: "Stretch"
        case .easy: "Easy"
        case .test: "Test"
        case .goal: "Goal"
        case .halfStep: "Half step"
        }
    }

    /// What it's for, in a few words (Today, the Plan tab).
    public var purpose: String {
        switch self {
        case .settle: "Last week's step, as even repeats"
        case .stretch: "This week's step"
        case .easy: "Lighter, and optional"
        case .test: "15 minutes non-stop"
        case .goal: "30 minutes non-stop"
        case .halfStep: "Half of next week's step"
        }
    }

    /// The week-6 test and the goal run: the check-in asks the test questions (T13).
    public var isTest: Bool { self == .test || self == .goal }

    /// The week's step: hard or incomplete means an Easy, then this again.
    public var isStep: Bool { self == .stretch || self == .test || self == .goal || self == .halfStep }
}

public struct PlanSession: Codable, Hashable, Sendable {
    public let role: SessionRole
    public let schedule: Schedule
}

public struct Stage: Codable, Hashable, Sendable {
    public let week: Int
    public let focus: String
    /// In order: Settle, Stretch (or test), Easy; week 10: Stretch, Easy, Goal.
    public let sessions: [PlanSession]

    /// Session `slot` (1-based), clamped.
    public func session(_ slot: Int) -> PlanSession { sessions[min(max(1, slot), sessions.count) - 1] }

    public func slot(of role: SessionRole) -> Int? { sessions.firstIndex { $0.role == role }.map { $0 + 1 } }

    /// The week's step: its Stretch, or week 6's test. The half step measures against it.
    public var step: PlanSession { sessions.first { $0.role == .stretch || $0.role == .test } ?? sessions[0] }
    public var stepSlot: Int { slot(of: step.role) ?? 1 }
    public var easySlot: Int { slot(of: .easy) ?? sessions.count }
}

/// A place on the plan: week (0-based) and session slot (1-based).
public struct Position: Codable, Hashable, Sendable {
    public var stage: Int
    public var slot: Int

    public init(stage: Int, slot: Int) {
        self.stage = stage
        self.slot = slot
    }

    public var session: PlanSession { ProgressionPlan.session(stage: stage, slot: slot) }

    /// "Week 5 · Settle"
    public var title: String { "Week \(stage + 1) · \(session.role.title)" }
}

/// A whole plan as data: every week with every session's schedule. Reports carry it (DR9), since in Phase CI the
/// coach may change a runner's plan (length, goal, warm-up) and the plan in code then no longer says what it was.
public struct TrainingPlan: Codable, Hashable, Sendable {
    public var version: Int
    public var weeks: [Stage]

    public init(version: Int, weeks: [Stage]) {
        self.version = version
        self.weeks = weeks
    }

    /// The plan everyone follows now.
    public static let standard = TrainingPlan(version: ProgressionPlan.version, weeks: ProgressionPlan.weeks)
}

/// The default 10-week plan to 30 minutes non-stop (≈ 5K at an easy pace), Phase T. Minutes; warm-up and
/// cool-down 5 min each. Shape from Run2Day (weeks 3–5, 9–10) and Isala (volume from week 7), small steps at
/// the end, an Easy before the goal run; the running part stays ≤ 35 min.
public enum ProgressionPlan {
    public static let sessionsPerStage = 3
    /// T5: stored and synced positions refer to this plan. Records and plans without it are from the 8-week plan.
    public static let version = 2

    public static let weeks: [Stage] = [
        stage(1, "Find an easy rhythm", settle: even(8, 1, 2), stretch: ladder([1, 1, 2, 1, 1, 2, 1, 2], walks: [2]),
              easy: even(6, 1, 2)),
        stage(2, "First three-minute runs", settle: even(6, 2, 2), stretch: even(1, 2, 2) + even(4, 3, 3),
              easy: even(8, 1, 2)),
        stage(3, "More of them, shorter walks", settle: even(4, 3, 3), stretch: even(6, 3, 2), easy: even(6, 2, 2)),
        stage(4, "Five-minute runs", settle: even(4, 4, 3), stretch: even(4, 5, 3), easy: even(5, 3, 2)),
        stage(5, "First ten minutes non-stop", settle: even(4, 6, 3), stretch: ladder([6, 10, 6, 6], walks: [2, 3, 2]),
              easy: even(4, 4, 2)),
        Stage(week: 6, focus: "Test: fifteen minutes non-stop", sessions: [
            session(6, .settle, even(4, 7, 2)), session(6, .test, nonStop(15)), session(6, .easy, even(4, 5, 2)),
        ]),
        stage(7, "30 minutes of running, fifteen at a time", settle: even(3, 10, 2),
              stretch: ladder([15, 10, 5], walks: [2]), easy: even(3, 7, 2)),
        stage(8, "Eighteen minutes", settle: even(2, 15, 3), stretch: ladder([18, 12], walks: [3]), easy: even(3, 8, 2)),
        stage(9, "Twenty minutes non-stop", settle: ladder([18, 12], walks: [2]), stretch: ladder([20, 12], walks: [2]),
              easy: even(3, 8, 2)),
        Stage(week: 10, focus: "Thirty minutes non-stop", sessions: [
            session(10, .stretch, ladder([25, 7], walks: [2])), session(10, .easy, even(2, 10, 2)), session(10, .goal, nonStop(30)),
        ]),
    ]

    public static var lastStage: Int { weeks.count - 1 }

    /// Session `slot` of week `stage` (0-based), both clamped.
    public static func session(stage: Int, slot: Int) -> PlanSession {
        weeks[min(max(0, stage), lastStage)].session(slot)
    }

    static func session(_ position: Position) -> PlanSession { session(stage: position.stage, slot: position.slot) }

    /// The role of a session that ran `schedule` at that place; nil for a manual schedule. A half step is
    /// recognised by its intervals.
    public static func role(of schedule: Schedule?, stage: Int?, slot: Int?) -> SessionRole? {
        guard let stage else { return nil }
        if let schedule, isHalfStep(schedule, stage: stage) { return .halfStep }
        return session(stage: stage, slot: slot ?? 1).role
    }

    // MARK: Own schedules on the plan (T14)

    /// Where a schedule of the runner's own sits on the plan: an exact copy of a plan session (not an Easy) is that
    /// session; else the furthest Settle, Stretch, test or goal run it matches or beats on both total running and
    /// longest run (walks ignored, exercise never counts). The ladder isn't monotonic (week 6's test runs 15 min in
    /// total, week 3's Settle less than week 2's Stretch), so the furthest one covered, not every step up to it.
    /// An Easy never counts. nil below week 1's Settle.
    public static func position(of schedule: Schedule) -> Position? {
        exactCopy(of: schedule) ?? furthest(total: schedule.totalRunSeconds, longest: schedule.longestRun)
    }

    /// What an own run scored, on what was run (T14): `runs` are the seconds of every run, extra rounds included,
    /// shortened or skipped runs at what was done. An exact copy run as planned is that session, unless the run
    /// went further than planned; then the furthest of the two.
    /// - Parameter upTo: the last week (0-based) it may score.
    public static func position(of schedule: Schedule, ran runs: [Int], upTo limit: Int = lastStage) -> Position? {
        let total = runs.reduce(0, +), longest = runs.max() ?? 0
        let covered = furthest(total: total, longest: longest, upTo: limit)
        let planned = schedule.runTargets
        guard let exact = exactCopy(of: schedule), exact.stage <= limit, runs.count >= planned.count,
              zip(runs, planned).allSatisfy({ $0 >= $1 }) else { return covered }
        guard total > schedule.totalRunSeconds || longest > schedule.longestRun, let covered else { return exact }
        return order(covered) > order(exact) ? covered : exact
    }

    /// The plan session (not an Easy) with exactly these intervals.
    private static func exactCopy(of schedule: Schedule) -> Position? {
        scored.first { session($0).schedule.blocks == schedule.blocks }
    }

    /// The furthest Settle, Stretch, test or goal run, up to week `limit`, with no more total running and no
    /// longer run than these.
    private static func furthest(total: Int, longest: Int, upTo limit: Int = lastStage) -> Position? {
        scored.last {
            let planned = session($0).schedule
            return $0.stage <= limit && planned.totalRunSeconds <= total && planned.longestRun <= longest
        }
    }

    /// Every session an own run can score as, in plan order: never an Easy.
    private static let scored: [Position] = weeks.indices.flatMap { stage in
        weeks[stage].sessions.indices.filter { weeks[stage].sessions[$0].role != .easy }
            .map { Position(stage: stage, slot: $0 + 1) }
    }

    /// How many runs of a session must reach a length to count (early step-up): half of them, rounded up,
    /// or 2, whichever is fewer.
    public static func blocksNeeded(rounds: Int) -> Int { min(2, (max(1, rounds) + 1) / 2) }

    // MARK: Half step (T7)

    /// The half step after week `stage`: next week's step, with no run longer than halfway (rounded down to
    /// 30 s) between this week's longest run and next week's. nil in the last week.
    public static func halfStep(after stage: Int) -> Schedule? {
        guard stage >= 0, stage < lastStage else { return nil }
        let from = weeks[stage].step.schedule.longestRun
        let next = weeks[stage + 1].step.schedule
        let cap = from + (next.longestRun - from) / 2 / 30 * 30
        let blocks = next.blocks.map { block -> Block in
            guard case let .runWalk(rounds, run, walk) = block else { return block }
            return .runWalk(rounds: rounds, run: min(run, cap), walk: walk)
        }
        return Schedule(name: "Half step to week \(stage + 2)", warmUp: next.warmUp, blocks: blocks, coolDown: next.coolDown)
    }

    /// Whether `schedule` is the half step after week `stage`. Judged on the blocks only.
    public static func isHalfStep(_ schedule: Schedule, stage: Int?) -> Bool {
        guard let stage, let half = halfStep(after: stage) else { return false }
        return schedule.blocks == half.blocks
    }

    // MARK: Order

    public static func order(_ position: Position) -> Int { position.stage * sessionsPerStage + position.slot - 1 }

    /// What follows week `stage`'s Easy: next week's first session, or in week 10 the goal run.
    static func afterEasy(_ stage: Int) -> Position {
        let week = weeks[stage]
        if week.easySlot < week.sessions.count { return Position(stage: stage, slot: week.easySlot + 1) }
        return stage < lastStage ? Position(stage: stage + 1, slot: 1) : Position(stage: stage, slot: week.stepSlot)
    }

    /// The session before `position`, skipping Easies (the gap rule's repeat); nil at the very start.
    static func previous(_ position: Position) -> Position? {
        let week = weeks[position.stage]
        if let slot = (1..<max(1, position.slot)).reversed().first(where: { week.session($0).role != .easy }) {
            return Position(stage: position.stage, slot: slot)
        }
        guard position.stage > 0 else { return nil }
        return Position(stage: position.stage - 1, slot: weeks[position.stage - 1].stepSlot)
    }

    // MARK: Complaints (T6)

    /// Where a complaint score of 4 or more after a session sends the runner (Isala): a recovery Easy picked by
    /// role and week, or week 1 from 7. Never before week 1. nil below 4 (3 repeats the session).
    /// - Parameter role: the session's role; a manual run counts as a Settle.
    static func afterComplaint(_ score: Int, role: SessionRole, stage: Int) -> Position? {
        guard score >= 4 else { return nil }
        guard score < 7 else { return Position(stage: 0, slot: 1) }
        let back = (role == .settle ? 1 : 0) + (score >= 5 ? 1 : 0)
        let week = max(0, stage - back)
        return Position(stage: week, slot: weeks[week].easySlot)
    }

    // MARK: Migration (T5)

    /// The place on the 10-week plan of a session from the 8-week plan: where it sits as an own schedule would
    /// (`position(of:)`: the session with the same intervals, else the furthest it covers), at least week 1's
    /// Settle. Never an Easy: old weeks ran the same session three times, and three Easies in a row would read as
    /// step-ups kept off (T7). Records are decoded, and so placed, each time they are read.
    static func migrate(schedule: Schedule, stage: Int) -> Position {
        position(of: schedule) ?? Position(stage: 0, slot: 1)
    }

    // MARK: Building the table

    private static func even(_ rounds: Int, _ run: Int, _ walk: Int) -> [Block] {
        [.runWalk(rounds: rounds, run: run * 60, walk: walk * 60)]
    }

    /// Single runs with walks between them; one walk for all, or one per gap. The last block keeps a walk
    /// for extra rounds (none is planned after the last run).
    private static func ladder(_ runs: [Int], walks: [Int]) -> [Block] {
        runs.enumerated().map { index, run in
            .runWalk(rounds: 1, run: run * 60, walk: (index < walks.count ? walks[index] : walks.last ?? 0) * 60)
        }
    }

    private static func nonStop(_ minutes: Int) -> [Block] { [.runWalk(rounds: 1, run: minutes * 60, walk: 0)] }

    private static func session(_ week: Int, _ role: SessionRole, _ blocks: [Block]) -> PlanSession {
        PlanSession(role: role, schedule: Schedule(name: "Week \(week) \(role.title)", warmUp: 300, blocks: blocks, coolDown: 300))
    }

    private static func stage(_ week: Int, _ focus: String, settle: [Block], stretch: [Block], easy: [Block]) -> Stage {
        Stage(week: week, focus: focus, sessions: [
            session(week, .settle, settle), session(week, .stretch, stretch), session(week, .easy, easy),
        ])
    }
}

/// T3: the Easy after a Stretch (or test) is optional. A run started within 3 days of the Stretch (with
/// `DayCount`'s grace: until 76 h after it started) is the Easy; after that the plan runs `next` instead:
/// next week's first session, or the Stretch again after a hard one. No skip button: running or not decides
/// it (Dirk, 2026-12-19). Shared by phone and watch.
public struct OptionalEasy: Codable, Hashable, Sendable {
    public static let days = 3
    /// Until when a run is the Easy.
    public var until: Date
    /// What a later run runs instead.
    public var next: ActivePlan

    public init(until: Date, next: ActivePlan) {
        self.until = until
        self.next = next
    }

    /// The Easy drops when it wasn't run in time.
    public func drops(now: Date) -> Bool { now >= until }

    /// What comes after the window: "on to week 4", "on to the goal run", "the Stretch again".
    public var afterward: String {
        next.sessionInStage == 1 ? "on to week \((next.stageIndex ?? 0) + 1)"
            : next.role == .goal ? "on to the goal run" : "the \(next.role?.title ?? "Stretch") again"
    }

    public var reason: String {
        "More than \(Self.days) days since the Stretch, so the optional Easy drops: \(afterward)."
    }
}

/// What the rule layer needs to know about a finished session.
public struct SessionOutcome: Hashable, Sendable {
    public var date: Date
    public var stageIndex: Int?
    /// Which session of its week the watch ran (the role's slot). Places every planned run (H13, T2).
    public var sessionInStage: Int?
    public var completedPlannedRounds: Bool
    public var checkIn: CheckIn?
    /// Notable deviations from the schedule, as found by `RunAnalysis`.
    public var deviations: Set<Deviation.Kind>
    /// The schedule that was run: places manual sessions on the plan, and tells a half step from a normal session.
    public var schedule: Schedule?
    /// Actual seconds of each planned run (exercise never counts). For the early step-up.
    public var runs: [Int]
    /// T13: the watch saw the run block finish without a pause, skip or early end. nil when unknown.
    public var ranWhole: Bool?
    /// T14: actual seconds of every run, extra rounds included. Scores an own run on what was run. nil when
    /// unknown: the planned runs then, when they were all run.
    public var allRuns: [Int]?

    public init(date: Date, stageIndex: Int?, sessionInStage: Int? = nil, completedPlannedRounds: Bool,
                checkIn: CheckIn?, deviations: Set<Deviation.Kind> = [], schedule: Schedule? = nil, runs: [Int] = [],
                ranWhole: Bool? = nil, allRuns: [Int]? = nil) {
        self.date = date
        self.stageIndex = stageIndex
        self.sessionInStage = sessionInStage
        self.completedPlannedRounds = completedPlannedRounds
        self.checkIn = checkIn
        self.deviations = deviations
        self.schedule = schedule
        self.runs = runs
        self.ranWhole = ranWhole
        self.allRuns = allRuns
    }

    public init(_ record: SessionRecord, checkIn: CheckIn?) {
        let planned = record.schedule.rounds
        let all = record.schedule.mergingClosingWalk(record.segments).filter { $0.kind == .run }
        self.init(date: record.startedAt, stageIndex: record.stageIndex, sessionInStage: record.sessionInStage,
                  completedPlannedRounds: record.completedPlannedRounds, checkIn: checkIn,
                  deviations: Set(RunAnalysis.deviations(in: record).map(\.kind)), schedule: record.schedule,
                  runs: all.filter { $0.round <= planned }.map(\.actual), ranWhole: record.ranWhole,
                  allRuns: all.map(\.actual))
    }

    /// The role of the session that ran; nil for a manual run.
    public var role: SessionRole? { ProgressionPlan.role(of: schedule, stage: stageIndex, slot: sessionInStage) }

    /// T6: complaints after the run (1 without a check-in).
    var complaint: Int { checkIn?.complaintScore ?? 1 }

    /// Completed, comfortable, not Tough, no complaints worth repeating for.
    var wentWell: Bool {
        guard completedPlannedRounds else { return false }
        guard let checkIn else { return true }
        return checkIn.feeling != .tough && checkIn.comfortable && checkIn.complaintScore <= Complaint.goOn
    }

    /// T13: a test passed when it was run whole, out of breath too: the runner's answer, else what the watch saw.
    var passedTest: Bool { checkIn?.testPassed ?? ranWhole ?? completedPlannedRounds }

    /// At least `ProgressionPlan.blocksNeeded` of the planned runs lasted `length` or more.
    func reached(_ length: Int) -> Bool {
        runs.filter { $0 >= length }.count >= ProgressionPlan.blocksNeeded(rounds: max(runs.count, schedule?.rounds ?? 1))
    }

    // MARK: Own runs (T14)

    /// What was run: every run's seconds, extra rounds included.
    var ran: [Int] { allRuns ?? (completedPlannedRounds ? schedule?.runTargets ?? runs : runs) }

    /// An own run good enough to count on the plan: checked in, comfortable, not Tough, complaints 2 or less.
    /// Shortened ones count too, at what was run.
    var isGoodOwnRun: Bool {
        guard stageIndex == nil, schedule != nil, let checkIn else { return false }
        return checkIn.feeling != .tough && checkIn.comfortable && checkIn.complaintScore <= Complaint.goOn
    }

    /// The plan session a good own run scored, on what was run, up to week `limit`.
    func ownPosition(upTo limit: Int) -> Position? {
        guard isGoodOwnRun, let schedule else { return nil }
        return ProgressionPlan.position(of: schedule, ran: ran, upTo: limit)
    }

    /// What was run matches or beats `planned` on both total running and longest run.
    func covers(_ planned: Schedule) -> Bool {
        ran.reduce(0, +) >= planned.totalRunSeconds && (ran.max() ?? 0) >= planned.longestRun
    }

    /// The own run as a run of the session it counts as: done, and run whole.
    var countedAsPlanned: SessionOutcome {
        var counted = self
        counted.completedPlannedRounds = true
        counted.ranWhole = true
        return counted
    }

    /// The tapped reason for a deviation, or nil when it wasn't answered.
    public func reason(for kind: Deviation.Kind) -> DeviationReason? {
        checkIn?.reasons?[kind.rawValue]
    }
}

public enum Decision: String, Codable, Sendable {
    case start, proceed, advance, repeatSession, stepBack, repeatAfterGap, stepBackAfterGap, maintain
    /// Walk breaks keep running long: offered, never applied automatically.
    case stepBackStructural
    /// A Stretch run long because it felt good: next week's Stretch now. Offered only.
    case advanceEarly
    /// A good manual run above the plan pulls it up one week, never past the manual run's own level.
    case advanceFromManual
    /// Retired with M8's taste (T7). Kept so stored plans and infos from before still decode; never decided.
    case taste
    /// J3: an open injury note holds the step-up; the session just run comes again.
    case holdForInjury
    /// J4: a good run less than 48 h (44 with grace) after the previous one doesn't count toward stepping up.
    case restFirst
    /// T7: the step-up was kept off twice: a half step, offered only (Try it / Stay steady).
    case halfStep
    /// T3: the optional Easy dropped (skipped, or more than 3 days after the Stretch). Applied without asking.
    case easySkipped

    public var title: String {
        switch self {
        case .start: "Let's begin"
        case .proceed: "On track"
        case .advance: "Step up"
        case .repeatSession: "Repeat"
        case .stepBack: "Ease back"
        case .repeatAfterGap: "Welcome back"
        case .stepBackAfterGap: "Rebuild gently"
        case .maintain: "Hold steady"
        case .stepBackStructural: "Settle in"
        case .advanceEarly: "Ready early"
        case .advanceFromManual: "Catching up"
        case .taste: "A taste"
        case .holdForInjury: "Let it settle"
        case .restFirst: "Rest first"
        case .halfStep: "Half step"
        case .easySkipped: "Moving on"
        }
    }

    /// The decision as watches before J3/J4/T understand it (`PlanInfo`): they drop the whole info on an
    /// unknown value. Each maps to one that gives the same gap handling.
    public var wire: Decision {
        switch self {
        case .holdForInjury, .halfStep: .maintain
        case .restFirst: .repeatSession
        case .easySkipped: .advance
        default: self
        }
    }
}

public struct Suggestion: Codable, Hashable, Sendable {
    public var stageIndex: Int
    public var sessionInStage: Int
    public var decision: Decision
    public var reason: String
    /// T3: the next session is an optional Easy: until when, and what runs instead.
    public var optionalEasy: OptionalEasy?
    /// The normal plan behind an offer (`.stepBackStructural`, `.advanceEarly`, `.halfStep`): what
    /// "Keep mine" / "Stay steady" applies, and what ignoring the card means. Stored in an array so the
    /// struct can hold one of its own kind.
    private var fallbackStorage: [Suggestion] = []

    /// For the diagnostics reports (Phase DR).
    private enum CodingKeys: String, CodingKey {
        case stageIndex, sessionInStage, decision, reason, optionalEasy, fallbackStorage = "fallback"
    }

    public init(stageIndex: Int, sessionInStage: Int, decision: Decision, reason: String,
                optionalEasy: OptionalEasy? = nil) {
        self.stageIndex = stageIndex
        self.sessionInStage = sessionInStage
        self.decision = decision
        self.reason = reason
        self.optionalEasy = optionalEasy
    }

    init(_ position: Position, decision: Decision, reason: String, optionalEasy: OptionalEasy? = nil) {
        self.init(stageIndex: position.stage, sessionInStage: position.slot, decision: decision, reason: reason,
                  optionalEasy: optionalEasy)
    }

    public var fallback: Suggestion? {
        get { fallbackStorage.first }
        set { fallbackStorage = newValue.map { [$0] } ?? [] }
    }

    /// What "Keep mine" / "Stay steady" applies instead: the normal plan. Only set for offers.
    public var alternative: ActivePlan? { fallback.map(ActivePlan.init) }

    public var role: SessionRole { decision == .halfStep ? .halfStep : ProgressionPlan.session(stage: stageIndex, slot: sessionInStage).role }

    public var schedule: Schedule {
        if decision == .halfStep, let half = ProgressionPlan.halfStep(after: stageIndex) { return half }
        return ProgressionPlan.session(stage: stageIndex, slot: sessionInStage).schedule
    }

    public var stage: Stage { ProgressionPlan.weeks[min(max(0, stageIndex), ProgressionPlan.lastStage)] }

    /// Where the runner stands. An early step-up or a half step is only an offer (staying steady is the
    /// default), so it doesn't move them until they try it.
    public var position: Suggestion {
        guard decision == .advanceEarly || decision == .halfStep, var stay = fallback else { return self }
        stay.reason = reason
        return stay
    }

    /// What applies when the card is ignored: the fallback of an offer, else this. The watch on its own (T4)
    /// can't offer anything, so it runs this.
    public var whenIgnored: Suggestion { fallback ?? self }

    /// Stable key used to remember "keep mine" decisions.
    public var key: String { "\(stageIndex)-\(sessionInStage)-\(decision.rawValue)" }
}

/// Tunable thresholds for the rule layer.
public struct ProgressionPolicy: Sendable {
    /// A gap of at least this many days repeats the last session.
    public var repeatAfterDays = 6
    /// A gap of at least this many days steps back one stage.
    public var stepBackAfterDays = 12
    /// A gap of at least this many days steps back two stages.
    public var stepBackTwoAfterDays = 24
    /// Structural walking: a walk extended in `structuralCount` of the last `structuralWindow` planned sessions.
    public var structuralWindow = 5
    public var structuralCount = 3
    /// Early step-up: no soreness, discomfort or Tough in the last `earlyWindow` sessions of the plan.
    public var earlyWindow = 3
    /// No early step-up within this many days of a step-back or of a hard run right after an early step-up.
    public var earlyCooldownDays = 14

    public init() {}
    public static let standard = ProgressionPolicy()
}

/// Deterministic hold / repeat / step-back logic. The language model never decides any of this.
///
/// The fold places every planned run where the watch ran it (the record's week and session), then moves on by
/// that session's role (T2): a good Settle → the Stretch; a good Stretch or a passed test → the optional Easy,
/// then next week; a hard Settle → the Settle again; a hard Stretch or a test "not yet" → an Easy, then the
/// step again; an Easy (whatever it felt like) → next week. Complaints of 3 or more come first (T6).
public enum ProgressionRules {
    /// - Parameters:
    ///   - structuralDeclinedAt: when the runner last declined a structural step-back;
    ///     only later sessions count toward a new pattern.
    ///   - hasOpenInjury: an open injury note holds any step-up and makes the Easy compulsory (J3). It can
    ///     only make the plan more careful.
    public static func suggestion(
        history: [SessionOutcome], now: Date, policy: ProgressionPolicy = .standard,
        structuralDeclinedAt: Date? = nil, hasOpenInjury: Bool = false
    ) -> Suggestion {
        let plan = ProgressionPlan.weeks
        let lastStage = ProgressionPlan.lastStage
        let sessions = history.sorted { $0.date < $1.date }

        let notStarted = Suggestion(stageIndex: 0, sessionInStage: 1, decision: .start,
                                    reason: "Start easy: short runs with generous walk breaks.")
        // The gap clock counts from any session.
        guard let last = sessions.last else { return notStarted }
        // Only a planned session, or a manual one that steps the plan up, starts the plan.
        var started = sessions.contains { $0.stageIndex != nil }

        var pos = Position(stage: 0, slot: 1)
        var decision = Decision.start
        var reason = ""
        // After a hard Stretch (or a test "not yet"): the step to run again once the Easy is done.
        var retry: Int?
        // `pos` is an Easy that isn't optional: a complaint sent the runner there (T6).
        var recovery = false
        // Start of the step run that made `pos` an optional Easy, for its 3-day window (T3).
        var easyFrom: Date?
        // The session the latest step up left, while that step up stands: the injury hold goes back to it (J3).
        var stepUpFrom: Position?
        // Planned sessions since the last step-back, for the structural walking rule.
        var sinceStepBack: [SessionOutcome] = []
        // For the early step-up cooldowns and limits.
        var lastStepBack: Date?
        var lastHardAfterEarly: Date?
        var weeksLeftEarly: Set<Int> = []
        // Sessions of the plan's weeks with the week they counted in: planned ones, and good manual runs at
        // the plan's level (M8b). For the early step-up.
        var weekSessions: [(outcome: SessionOutcome, stage: Int)] = []
        // Step-ups to the next week the runner kept off ("Keep mine"), in a row, and for which week (T7).
        var declined = (week: -1, count: 0)
        // Good own runs so far, for catching up (T14).
        var ownRuns: [SessionOutcome] = []

        func set(_ position: Position, _ newDecision: Decision, _ newReason: String, stepUp: Bool = false, from: Position? = nil) {
            stepUpFrom = stepUp ? from : nil
            pos = position
            decision = newDecision
            reason = newReason
        }

        /// J4: whether `outcome` started a full rest after the run before it (any kind of run, start to start).
        /// Without it a good run doesn't count toward stepping up.
        func rested(_ outcome: SessionOutcome, after previous: Date?) -> Bool {
            guard !RestRule.isRested(previous: previous, next: outcome.date), let previous else { return true }
            decision = .restFirst
            reason = "Good run, but it came \(RestRule.hours(from: previous, to: outcome.date)) hours after the one "
                + "before, so it doesn't count toward stepping up yet. A rest day between runs gives tendons and "
                + "muscles the time they need to recover."
            return false
        }

        /// A session at `ran` with its role, complaints 2 or less: where it leads.
        func progress(_ outcome: SessionOutcome, at ran: Position, role: SessionRole, previous: Date?) {
            let week = plan[ran.stage]
            switch role {
            case .settle:
                guard outcome.wentWell else {
                    easyFrom = nil
                    let tough = outcome.checkIn.map { $0.feeling == .tough || !$0.comfortable } ?? false
                    set(ran, .repeatSession, tough ? "That one felt hard. Repeating it lets your body catch up."
                        : "You stopped before the planned rounds, so this session comes around again.")
                    return
                }
                guard rested(outcome, after: previous) else { easyFrom = nil; set(ran, decision, reason); return }
                let next = Position(stage: ran.stage, slot: week.stepSlot)
                set(next, .proceed, "Settle done, nice and steady. Next: this week's \(week.step.role.title.lowercased()), "
                    + "\(week.step.schedule.summary).", stepUp: true, from: ran)
            case .easy:
                let target = retry.map { Position(stage: ran.stage, slot: $0) } ?? ProgressionPlan.afterEasy(ran.stage)
                let again = retry != nil
                (retry, recovery, easyFrom) = (nil, false, nil)
                if target.stage > ran.stage {
                    set(target, .advance, "Week \(ran.stage + 1) done. On to week \(target.stage + 1): "
                        + "\(plan[target.stage].focus.lowercased()).", stepUp: true, from: ran)
                } else if again {
                    set(target, .proceed, "Easy done. Now the \(ProgressionPlan.session(target).role.title.lowercased()) "
                        + "again, with fresh legs.", stepUp: true, from: ran)
                } else {
                    set(target, .proceed, "Easy done. Next: the goal run, 30 minutes non-stop.", stepUp: true, from: ran)
                }
            case .stretch, .test, .goal, .halfStep:
                let passed = role.isTest ? outcome.passedTest : outcome.wentWell
                guard passed else {
                    // Not yet: an Easy first, then the step again. After a half step the step up is offered again.
                    let easy = Position(stage: ran.stage, slot: week.easySlot)
                    let tough = outcome.checkIn.map { $0.feeling == .tough || !$0.comfortable } ?? false
                    set(easy, .repeatSession, role.isTest
                        ? "Not yet, and that's fine: it's a big step. An Easy run first, then the \(role.title.lowercased()) again."
                        : tough ? "That \(role.title.lowercased()) felt hard. An Easy run first, then try it again."
                        : "You stopped before the end. An Easy run first, then the \(role.title.lowercased()) again.")
                    retry = role == .halfStep ? nil : ran.slot
                    recovery = false
                    easyFrom = outcome.date
                    return
                }
                guard rested(outcome, after: previous) else { easyFrom = nil; set(ran, decision, reason); return }
                switch role {
                case .goal:
                    easyFrom = nil
                    set(ran, .maintain, "30 minutes non-stop. You did it! Keep running it, steady and easy, and enjoy it.")
                case .halfStep:
                    easyFrom = nil
                    set(Position(stage: ran.stage + 1, slot: 1), .advance,
                        "The half step went well. Time to step up to week \(ran.stage + 2).", stepUp: true, from: ran)
                default:
                    let then = ran.stage < lastStage ? "start week \(ran.stage + 2)" : "go on to the goal run"
                    set(Position(stage: ran.stage, slot: week.easySlot), .proceed, (role == .test
                        ? "Test passed: 15 minutes non-stop! " : "Stretch done! ")
                        + "An Easy run next if you like, within \(OptionalEasy.days) days. Run later, and you \(then).")
                    retry = nil
                    recovery = false
                    easyFrom = outcome.date
                }
            }
        }

        for (index, outcome) in sessions.enumerated() {
            let previous = index > 0 ? sessions[index - 1].date : nil
            var isFirstAfterEarly = false
            if let s = outcome.stageIndex {
                let stage = min(max(0, s), lastStage)
                let ran = Position(stage: stage, slot: min(max(1, outcome.sessionInStage ?? 1), plan[stage].sessions.count))
                let expected = pos
                // The watch dropped an optional Easy (skipped, or too late): no deviation (T3).
                let skipped = easyFrom != nil && !recovery && expected.slot == plan[expected.stage].easySlot
                    && ran == (retry.map { Position(stage: expected.stage, slot: $0) } ?? ProgressionPlan.afterEasy(expected.stage))
                if ran != expected, !skipped, outcome.role != .halfStep {
                    // A lower week from its first session means a step-back was applied (gap or accepted offer).
                    if ran.stage < expected.stage, ran.slot == 1 { sinceStepBack = []; lastStepBack = outcome.date; declined = (-1, 0) }
                    // The week below right after a step-up: the runner kept that step-up off (or a gap repeat).
                    if ran.stage == expected.stage - 1, ran.slot > 1, decision == .advance {
                        declined = declined.week == ran.stage ? (ran.stage, declined.count + 1) : (ran.stage, 1)
                    }
                    // Further on than the plan: an accepted early step-up.
                    if ProgressionPlan.order(ran) > ProgressionPlan.order(expected) {
                        weeksLeftEarly.insert(expected.stage)
                        isFirstAfterEarly = true
                    }
                }
                if ran != expected { (retry, recovery) = (skipped ? retry : nil, false) }
                if ran != expected, !skipped { easyFrom = nil }
                pos = ran
                sinceStepBack.append(outcome)
                weekSessions.append((outcome, stage))
            }
            let isManual = outcome.stageIndex == nil
            let complaint = outcome.complaint
            if isFirstAfterEarly, let check = outcome.checkIn,
               check.feeling == .tough || !check.comfortable || check.complaintScore > Complaint.goOn {
                lastHardAfterEarly = outcome.date
            }

            if complaint >= 3 {
                // T6: complaints come first, also after a manual run (as a Settle at the plan's week).
                let role = isManual ? .settle : outcome.role ?? .settle
                easyFrom = nil
                if let target = ProgressionPlan.afterComplaint(complaint, role: role, stage: pos.stage) {
                    sinceStepBack = []
                    lastStepBack = outcome.date
                    declined = (-1, 0)
                    retry = nil
                    recovery = ProgressionPlan.session(target).role == .easy
                    set(target, .stepBack, complaint >= 7
                        ? "Complaints of \(complaint) out of 10: back to week 1 to rebuild. Easy does it, and see a "
                            + "professional if it doesn't settle."
                        : "Complaints of \(complaint) out of 10, so the next run is week \(target.stage + 1)'s Easy. "
                            + "Back off now, build up again once it's settled.")
                } else {
                    if role == .easy { recovery = true }
                    set(pos, .repeatSession, "Some complaints (3 out of 10): the same session again until it feels fine.")
                }
            } else if isManual {
                // T14: a good own run scores a plan session on what was run. Beyond the current session: that
                // session, at most one week further, once 2 of the last 3 good own runs reach it (and rested).
                // Covering the current session: run instead of it (never a recovery Easy). Below: ignored.
                guard outcome.isGoodOwnRun else { continue }
                ownRuns.append(outcome)
                let limit = min(pos.stage + 1, lastStage)
                let scores = ownRuns.suffix(3).compactMap { $0.ownPosition(upTo: limit) }
                    .sorted { ProgressionPlan.order($0) > ProgressionPlan.order($1) }
                if let this = outcome.ownPosition(upTo: limit), scores.count >= 2,
                   RestRule.isRested(previous: started ? previous : nil, next: outcome.date) {
                    let reached = ProgressionPlan.order(this) <= ProgressionPlan.order(scores[1]) ? this : scores[1]
                    if ProgressionPlan.order(reached) > ProgressionPlan.order(pos) {
                        let from = pos
                        started = true
                        (retry, recovery, easyFrom) = (nil, false, nil)
                        weekSessions.append((outcome, reached.stage))
                        progress(outcome.countedAsPlanned, at: reached, role: reached.session.role, previous: nil)
                        let why = "Your own runs reached \(reached.title), so the plan catches up. "
                        if decision == .proceed || decision == .advance {
                            set(pos, .advanceFromManual, why + reason, stepUp: true, from: from)
                        } else {
                            reason = why + reason
                        }
                        continue
                    }
                }
                guard !recovery, outcome.covers(ProgressionPlan.session(pos).schedule) else { continue }
                started = true
                weekSessions.append((outcome, pos.stage))
                progress(outcome.countedAsPlanned, at: pos, role: ProgressionPlan.session(pos).role, previous: previous)
            } else {
                progress(outcome, at: pos, role: outcome.role ?? .settle, previous: previous)
            }
        }

        guard started else { return notStarted }

        // T3: an Easy right after the step run that led to it is optional, unless something is sore.
        var optionalEasy: OptionalEasy?
        if let from = easyFrom, from == last.date, !recovery, !hasOpenInjury, pos.slot == plan[pos.stage].easySlot {
            let next = retry.map { Position(stage: pos.stage, slot: $0) } ?? ProgressionPlan.afterEasy(pos.stage)
            optionalEasy = OptionalEasy(until: DayCount.within(OptionalEasy.days, after: from),
                                        next: ActivePlan(Suggestion(next, decision: .easySkipped, reason: "")))
        }

        // J3: an open injury note holds the latest step up: the session just run comes again.
        if hasOpenInjury, let from = stepUpFrom {
            let role = ProgressionPlan.session(from).role
            set(from, .holdForInjury, "You mentioned something sore, so the plan stays with week \(from.stage + 1)'s "
                + "\(role.title.lowercased()) for now. The step up waits until that has settled; staying steady is the careful choice.")
        }

        // T3: the optional Easy drops after its window (shared with the watch: `GapRule.adjust`).
        if let easy = optionalEasy, easy.drops(now: now), let stage = easy.next.stageIndex {
            set(Position(stage: stage, slot: easy.next.sessionInStage ?? 1), .easySkipped, easy.reason)
            optionalEasy = nil
        }

        // Gap handling, measured from the last session of any kind (shared with the watch).
        let gapDays = GapRule.days(since: last.date, now: now)
        if let gap = GapRule.apply(stage: pos.stage, slot: pos.slot, decision: decision, gapDays: gapDays, policy: policy) {
            set(Position(stage: gap.stage, slot: gap.slot), gap.decision, gap.reason)
            optionalEasy = nil
        }

        let normal = Suggestion(pos, decision: decision, reason: reason, optionalEasy: optionalEasy)

        // Walk breaks that keep running long: offer the week below the one actually run,
        // unless pain or a gap already steps back. Declining falls back to the normal plan.
        if let declined = structuralDeclinedAt { sinceStepBack.removeAll { $0.date <= declined } }
        let ranWeek = min(pos.stage, sessions.last(where: { $0.stageIndex != nil })?.stageIndex ?? 0)
        if ranWeek > 0, decision != .stepBack, decision != .stepBackAfterGap,
           let (hits, window) = StructuralWalking.pattern(sinceStepBack, policy: policy) {
            let runs = hits == window ? "in your last \(hits) runs" : "in \(hits) of your last \(window) runs"
            var offer = Suggestion(
                stageIndex: ranWeek - 1, sessionInStage: 1, decision: .stepBackStructural,
                reason: "Your walk breaks ran long \(runs). A week back lets the running catch up. "
                    + "Prefer to carry on with week \(pos.stage + 1)? Tap Keep mine.")
            offer.fallback = normal
            return offer
        }

        // A Stretch that went long because it felt good, as long as next week's: offer next week's Stretch now,
        // instead of the Easy and next week's Settle. Never into the test week or the last week.
        let cooldownStart = now.addingTimeInterval(-Double(policy.earlyCooldownDays) * 86_400)
        if decision == .proceed, optionalEasy != nil, !hasOpenInjury, pos.stage + 1 < lastStage,
           plan[pos.stage + 1].step.role == .stretch, !weeksLeftEarly.contains(pos.stage),
           let latest = weekSessions.last, latest.outcome.date == last.date, latest.outcome.role == .stretch,
           latest.stage == pos.stage,
           (lastStepBack ?? .distantPast) < cooldownStart, (lastHardAfterEarly ?? .distantPast) < cooldownStart,
           EarlyStepUp.isReady(latest, window: weekSessions.suffix(policy.earlyWindow)) {
            let next = plan[pos.stage + 1]
            var offer = Suggestion(
                stageIndex: pos.stage + 1, sessionInStage: next.stepSlot, decision: .advanceEarly,
                reason: "You kept running because it felt good, as long as next week's runs, and nothing hurt. You could "
                    + "go straight to week \(pos.stage + 2)'s Stretch, or stay steady with the Easy and week "
                    + "\(pos.stage + 2)'s Settle first.")
            offer.fallback = normal
            return offer
        }

        // T7: the step-up to this week was kept off twice in a row. Offer a half step instead, staying steady
        // with the week below as the fallback.
        let kept = pos.stage - 1
        if decision == .advance, declined.week == kept, declined.count >= 2, !hasOpenInjury,
           let half = ProgressionPlan.halfStep(after: kept) {
            let slot = plan[kept].easySlot
            var offer = Suggestion(
                stageIndex: kept, sessionInStage: slot, decision: .halfStep,
                reason: "You've kept week \(kept + 1) twice instead of stepping up. Maybe a half step? Week \(kept + 2)'s "
                    + "Stretch with runs of at most \(Format.minutes(half.longestRun)): \(half.summary).")
            offer.fallback = Suggestion(stageIndex: kept, sessionInStage: slot, decision: .proceed,
                                        reason: "Stay steady with week \(kept + 1).")
            return offer
        }

        return normal
    }
}

extension SessionRecord {
    /// T14: what an own run scored on the plan, on what was run (extra rounds included); nil for a planned run or
    /// below week 1. Whether it counted is the fold's call (good runs only, 2 of 3 to catch up).
    public var ownPosition: Position? {
        guard stageIndex == nil else { return nil }
        let runs = schedule.mergingClosingWalk(segments).filter { $0.kind == .run }.map(\.actual)
        return ProgressionPlan.position(of: schedule, ran: runs)
    }
}

/// The schedule the watch will run next. `stageIndex == nil` means a manual schedule,
/// which always wins over the automatic progression.
public struct ActivePlan: Codable, Hashable, Sendable {
    public var schedule: Schedule
    public var stageIndex: Int?
    public var sessionInStage: Int?
    /// T5: which plan the position refers to (`ProgressionPlan.version`). Plans from before the 10-week plan
    /// have none; they are placed on it when decoded.
    public var planVersion: Int?

    public init(schedule: Schedule, stageIndex: Int? = nil, sessionInStage: Int? = nil) {
        self.schedule = schedule
        self.stageIndex = stageIndex
        self.sessionInStage = sessionInStage
        planVersion = ProgressionPlan.version
    }

    public init(_ suggestion: Suggestion) {
        self.init(schedule: suggestion.schedule, stageIndex: suggestion.stageIndex, sessionInStage: suggestion.sessionInStage)
    }

    /// T5: a plan of the 8-week plan becomes the matching session of the 10-week plan (`ProgressionPlan.migrate`).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schedule = try c.decode(Schedule.self, forKey: .schedule)
        stageIndex = try c.decodeIfPresent(Int.self, forKey: .stageIndex)
        sessionInStage = try c.decodeIfPresent(Int.self, forKey: .sessionInStage)
        planVersion = try c.decodeIfPresent(Int.self, forKey: .planVersion)
        if planVersion == nil, let stage = stageIndex {
            let place = ProgressionPlan.migrate(schedule: schedule, stage: stage)
            (stageIndex, sessionInStage) = (place.stage, place.slot)
            schedule = ProgressionPlan.session(place).schedule
        }
        planVersion = ProgressionPlan.version
    }

    public var isManual: Bool { stageIndex == nil }

    /// The session's role in its week; nil for a manual schedule.
    public var role: SessionRole? { ProgressionPlan.role(of: schedule, stage: stageIndex, slot: sessionInStage) }

    /// "Week 3 · Stretch", "Week 6 · Test", "My schedule".
    public var title: String {
        guard let stageIndex, let role else { return "My schedule" }
        return "Week \(stageIndex + 1) · \(role.title)"
    }

    /// T14: Today's title. An own schedule with what it counts as on the plan: "My schedule ≈ Week 5 · Settle".
    public var countsAsTitle: String {
        guard isManual, let position = ProgressionPlan.position(of: schedule) else { return title }
        return "\(title) ≈ \(position.title)"
    }

    public static let initial = ActivePlan(ProgressionRules.suggestion(history: [], now: .now))
}
