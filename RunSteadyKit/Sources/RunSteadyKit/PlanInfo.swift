import Foundation

/// What the phone sends along with the active plan (next to it, under its own key). The watch has no rules (Phase
/// RF): everything that can change without the phone is in here.
public struct PlanInfo: Codable, Hashable, Sendable {
    /// When the plan last changed, or the runner last decided about it.
    public var decidedAt: Date
    /// Heart rate zones from the phone's date of birth. The watch falls back to its own.
    public var zones: HeartRateZones?
    /// T3: the plan is an optional Easy: until when, and what runs instead after that.
    public var optionalEasy: OptionalEasy?
    /// After so many days without a run: this session.
    public var table: [PlanTableEntry]?
    /// Start of the last run the phone knew of. A later one on the watch isn't in this plan yet.
    public var lastRun: Date?

    public init(decidedAt: Date, zones: HeartRateZones? = nil, optionalEasy: OptionalEasy? = nil,
                table: [PlanTableEntry]? = nil, lastRun: Date? = nil) {
        self.decidedAt = decidedAt
        self.zones = zones
        self.optionalEasy = optionalEasy
        self.table = table
        self.lastRun = lastRun
    }

    /// What goes with `state.forWatch.plan`.
    public init(_ state: PlanState, decidedAt: Date, zones: HeartRateZones?) {
        let watch = state.forWatch
        self.init(decidedAt: decidedAt, zones: zones, optionalEasy: watch.optionalEasy, table: watch.table, lastRun: state.lastRun)
    }
}

/// What the watch runs now: a lookup in what the phone sent, no rules (Phase RF).
public struct WatchPick: Hashable, Sendable {
    public var plan: ActivePlan
    /// Where it came from, reported with the run (DR11): "plan", "after 12 days", "Easy dropped", "last run again".
    public var source: String
    /// A break: "Welcome back, it's been 2 weeks".
    public var daysOff: Int?
    /// The plan is the optional Easy, still in time.
    public var optionalEasy: OptionalEasy?

    /// - Parameter lastRun: the watch's own last run.
    public init(plan: ActivePlan, info: PlanInfo?, lastRun: SessionRecord?, now: Date) {
        self.plan = plan
        source = "plan"
        guard !plan.isManual, let info else { return }
        // Ran after the phone made this plan: that session stays until the phone has a new one, so a session it
        // stepped back to isn't undone.
        if let lastRun, let stage = lastRun.stageIndex, lastRun.startedAt > info.lastRun ?? .distantPast,
           lastRun.startedAt.addingTimeInterval(Double(lastRun.duration)) > info.decidedAt {
            self.plan = ActivePlan(schedule: lastRun.schedule, stageIndex: stage, sessionInStage: lastRun.sessionInStage)
            source = "last run again"
            return
        }
        if let entry = info.table?.last(where: { $0.from <= now }) {
            self.plan = entry.plan
            source = "after \(entry.days) days"
            daysOff = GapRule.days(since: info.lastRun, now: now)
        } else if let easy = info.optionalEasy {
            if easy.drops(now: now) {
                (self.plan, source) = (easy.next, "Easy dropped")
            } else {
                optionalEasy = easy
            }
        }
    }
}
