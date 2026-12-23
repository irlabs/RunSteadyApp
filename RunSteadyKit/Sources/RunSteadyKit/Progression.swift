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
    /// Retired in Phase RF (T7's half step). Kept so what was stored with it still decodes; never made.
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
        case .halfStep: "A smaller step"
        }
    }

    /// The week-6 test and the goal run: the check-in asks the test questions (T13).
    public var isTest: Bool { self == .test || self == .goal }

    /// The week's step: not done means an optional Easy, then this again.
    public var isStep: Bool { self == .stretch || self == .test || self == .goal }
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

    /// The week's step: its Stretch, or week 6's test.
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

    public var lastStage: Int { weeks.count - 1 }

    public func session(_ position: Position) -> PlanSession {
        weeks[min(max(0, position.stage), lastStage)].session(position.slot)
    }

    func isEasy(_ position: Position) -> Bool { session(position).role == .easy }

    /// Week `stage`'s first session, never before week 1.
    func first(_ stage: Int) -> Position { Position(stage: min(max(0, stage), lastStage), slot: 1) }
    func step(_ stage: Int) -> Position { Position(stage: stage, slot: weeks[stage].stepSlot) }
    func easy(_ stage: Int) -> Position { Position(stage: max(0, stage), slot: weeks[max(0, stage)].easySlot) }

    /// What follows week `stage`'s Easy: next week's first session, or in week 10 the goal run.
    func afterEasy(_ stage: Int) -> Position {
        let week = weeks[stage]
        if week.easySlot < week.sessions.count { return Position(stage: stage, slot: week.easySlot + 1) }
        return stage < lastStage ? first(stage + 1) : step(stage)
    }

    /// The session before `position`, skipping Easies (6 days off repeats it); nil at the very start.
    func previous(_ position: Position) -> Position? {
        let week = weeks[position.stage]
        if let slot = (1..<max(1, position.slot)).reversed().first(where: { week.session($0).role != .easy }) {
            return Position(stage: position.stage, slot: slot)
        }
        return position.stage > 0 ? step(position.stage - 1) : nil
    }

    /// Skipping ahead from week `stage`: the session after next week's step. Next week's test itself is never
    /// skipped: it's the milestone and the benchmark.
    func skipTarget(from stage: Int) -> Position? {
        guard stage < lastStage else { return nil }
        let next = step(stage + 1)
        if session(next).role == .test { return next }
        return stage + 1 < lastStage ? first(stage + 2) : afterEasy(stage + 1)
    }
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

    /// The role of the session at that place; nil without one (a manual schedule).
    public static func role(stage: Int?, slot: Int?) -> SessionRole? {
        stage.map { session(stage: $0, slot: slot ?? 1).role }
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

    // MARK: Order

    public static func order(_ position: Position) -> Int { position.stage * sessionsPerStage + position.slot - 1 }

    // MARK: Migration (T5)

    /// The place on the 10-week plan of a session from the 8-week plan: where it sits as an own schedule would
    /// (`position(of:)`: the session with the same intervals, else the furthest it covers), at least week 1's
    /// Settle. Never an Easy. Records are decoded, and so placed, each time they are read.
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

/// Why the next session is what it is: the chip on a card.
public enum Decision: String, Codable, Sendable {
    case start, proceed, advance, repeatSession, stepBack, repeatAfterGap, stepBackAfterGap, maintain
    /// Under two thirds of the session, twice in a row: last week's Settle, offered.
    case weekBack
    /// As much as next week's step, twice in a row: the session after it, offered.
    case skipAhead
    /// J3: an open injury note holds the step up; the session just run comes again.
    case holdForInjury
    /// J4: a good run less than 48 h (44 with grace) after the previous one doesn't count toward stepping up.
    case restFirst
    /// T3: the optional Easy dropped (more than 3 days after the Stretch).
    case easySkipped
    /// The last run has no check-in yet, so that session stays.
    case awaitingCheckIn

    /// Retired in Phase RF (and `taste` in T7). Kept so what was stored with them still decodes; never decided.
    case stepBackStructural, advanceEarly, advanceFromManual, halfStep, taste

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
        case .weekBack: "A week back"
        case .skipAhead: "Skip ahead"
        case .holdForInjury: "Let it settle"
        case .restFirst: "Rest first"
        case .easySkipped: "Moving on"
        case .awaitingCheckIn: "Check in first"
        case .stepBackStructural: "Settle in"
        case .advanceEarly: "Ready early"
        case .advanceFromManual: "Catching up"
        case .taste: "A taste"
        case .halfStep: "Half step"
        }
    }

    /// The plan changed because of days without a run.
    public var isAfterGap: Bool { self == .repeatAfterGap || self == .stepBackAfterGap }
}

public struct Suggestion: Codable, Hashable, Sendable {
    public var stageIndex: Int
    public var sessionInStage: Int
    public var decision: Decision
    public var reason: String
    /// T3: the next session is an optional Easy: until when, and what runs instead.
    public var optionalEasy: OptionalEasy?
    /// What to run, when that isn't the plan's own schedule for this place (a coach's variant, CI5).
    public var sessionToRun: Schedule?
    /// The normal plan behind an offer (`.weekBack`, `.skipAhead`): what "Keep mine" applies, and what ignoring
    /// the card means. Stored in an array so the struct can hold one of its own kind.
    private var fallbackStorage: [Suggestion] = []

    /// For the diagnostics reports (Phase DR).
    private enum CodingKeys: String, CodingKey {
        case stageIndex, sessionInStage, decision, reason, optionalEasy, sessionToRun, fallbackStorage = "fallback"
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

    /// What "Keep mine" applies instead: the normal plan. Only set for offers.
    public var alternative: ActivePlan? { fallback.map(ActivePlan.init) }

    public var place: Position { Position(stage: stageIndex, slot: sessionInStage) }

    public var role: SessionRole { place.session.role }

    public var schedule: Schedule { sessionToRun ?? place.session.schedule }

    public var stage: Stage { ProgressionPlan.weeks[min(max(0, stageIndex), ProgressionPlan.lastStage)] }

    /// What applies when the card is ignored: the fallback of an offer, else this.
    public var whenIgnored: Suggestion { fallback ?? self }

    /// Stable key used to remember "keep mine" decisions.
    public var key: String { "\(stageIndex)-\(sessionInStage)-\(decision.rawValue)" }
}

extension SessionRecord {
    /// T14: what an own run scored on the plan, on what was run (extra rounds included); nil for a planned run or
    /// below week 1. For the coach and the reports; the rules judge it against the session the plan had.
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
    public var role: SessionRole? { ProgressionPlan.role(stage: stageIndex, slot: sessionInStage) }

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

    public static let initial = ActivePlan(schedule: ProgressionPlan.weeks[0].sessions[0].schedule, stageIndex: 0, sessionInStage: 1)
}
