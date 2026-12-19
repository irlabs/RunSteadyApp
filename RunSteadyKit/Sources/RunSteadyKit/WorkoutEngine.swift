import Foundation

/// Timer-style workout state machine. It never advances on its own: when a segment's target
/// is reached it reports `.targetReached` once and keeps counting until `next()` is called.
/// Time is fed in through `tick(_:)`, so the engine is deterministic and platform-free.
public struct WorkoutEngine: Sendable {
    public struct ActiveSegment: Hashable, Sendable {
        public var kind: SegmentKind
        public var round: Int
        public var target: Int
        public var elapsedExact: TimeInterval = 0

        public var elapsed: Int { Int(elapsedExact) }
        public var overrun: Int { max(0, elapsed - target) }
        public var remaining: Int { max(0, target - elapsed) }
        public var isOverTarget: Bool { elapsed >= target }
        public var progress: Double { target > 0 ? min(1, elapsedExact / Double(target)) : 1 }
    }

    public enum Event: Hashable, Sendable {
        case targetReached(SegmentKind)
        /// Still over target and next not tapped yet: repeats every `reminderEvery` seconds
        /// (`softReminderEvery` in an exercise block).
        case reminder(SegmentKind)
    }

    /// The default reminder intervals (M2): every 6 s for warm-up, run, walk and cool-down, every 30 s
    /// in an exercise block. Global, not per block.
    public static let reminderInterval: TimeInterval = 6
    public static let softReminderInterval: TimeInterval = 30
    /// What "+1 min" adds to an exercise or the cool-down.
    public static let extraMinute: Int = 60

    public let schedule: Schedule
    public private(set) var current: ActiveSegment
    public private(set) var completed: [SegmentRecord] = []
    public private(set) var isPaused = false
    public private(set) var isFinished = false
    private var targetAnnounced = false
    /// Seconds between reminders once the target is reached; nil for none.
    public let reminderEvery: TimeInterval?
    /// The same for exercise blocks, which always use the soft reminder; nil for none.
    public let softReminderEvery: TimeInterval?
    private var nextReminderAt: TimeInterval = .infinity
    /// The run, walk and exercise segments of the plan, in order (`Schedule.intervalSegments`).
    private let intervals: [PlannedSegment]
    /// Where `current` is in `intervals`; nil in warm-up, cool-down and extra rounds.
    private var position: Int?

    public init(schedule: Schedule, reminderEvery: TimeInterval? = nil, softReminderEvery: TimeInterval? = nil) {
        self.schedule = schedule
        self.reminderEvery = reminderEvery
        self.softReminderEvery = softReminderEvery
        intervals = schedule.intervalSegments
        current = ActiveSegment(kind: .warmUp, round: 0, target: schedule.warmUp)
        if schedule.warmUp <= 0 { startInterval(0) }
    }

    /// The segment `next()` would start, for a preview; nil after the cool-down.
    public var upcoming: PlannedSegment? {
        switch current.kind {
        case .coolDown: return nil
        case .warmUp: return intervals.first ?? PlannedSegment(kind: .run, round: 1, target: schedule.extraRun)
        default:
            if let position, position + 1 < intervals.count { return intervals[position + 1] }
            // T13: a non-stop run (the test, the goal run) has no extra rounds: the cool-down follows.
            if schedule.isNonStop { return PlannedSegment(kind: .coolDown, round: 0, target: schedule.coolDown) }
            if current.kind == .run, schedule.extraWalk > 0 {
                return PlannedSegment(kind: .walk, round: current.round, target: schedule.extraWalk)
            }
            return PlannedSegment(kind: .run, round: current.round + 1, target: schedule.extraRun)
        }
    }

    /// Which block `current` belongs to (0-based) and how many there are; nil outside the planned blocks.
    public var blockProgress: (index: Int, count: Int)? {
        guard let position, schedule.blocks.count > 1 else { return nil }
        let segment = intervals[position]
        var round = 0
        for (index, block) in schedule.blocks.enumerated() {
            switch block {
            case let .runWalk(rounds, _, _):
                round += max(0, rounds)
                if segment.kind != .exercise, segment.round <= round { return (index, schedule.blocks.count) }
            case .exercise:
                if segment.kind == .exercise, segment.round == round { return (index, schedule.blocks.count) }
            }
        }
        return nil
    }

    private var currentReminderEvery: TimeInterval? {
        current.kind == .exercise ? softReminderEvery : reminderEvery
    }

    public var totalElapsed: Int {
        completed.reduce(0) { $0 + $1.actual } + (isFinished ? 0 : current.elapsed)
    }

    public var extraRounds: Int { max(0, current.round - schedule.rounds) }

    /// True once the planned rounds are (about to be) done, i.e. when cool-down makes sense.
    public var isInFinalPlannedRoundOrBeyond: Bool {
        [.run, .walk, .exercise].contains(current.kind) && current.round >= schedule.rounds
    }

    @discardableResult
    public mutating func tick(_ dt: TimeInterval) -> [Event] {
        guard !isPaused, !isFinished, dt > 0 else { return [] }
        current.elapsedExact += dt
        if !targetAnnounced, current.isOverTarget {
            targetAnnounced = true
            if let reminderEvery = currentReminderEvery { nextReminderAt = Double(current.target) + reminderEvery }
            return [.targetReached(current.kind)]
        }
        if let reminderEvery = currentReminderEvery, current.elapsedExact >= nextReminderAt {
            // One reminder per tick; after a long tick the next one is a full interval later.
            nextReminderAt = current.elapsedExact + reminderEvery
            return [.reminder(current.kind)]
        }
        return []
    }

    /// The main action: close the current segment and start counting the following one.
    /// Warm-up → the planned runs, walks and exercise blocks in order → extra rounds of the last run-walk
    /// block, which just keep coming; cool-down → finished.
    public mutating func next() {
        guard !isFinished else { return }
        switch current.kind {
        case .warmUp:
            startInterval(0)
        case .coolDown:
            finish()
        case .run, .walk, .exercise:
            if let position, position + 1 < intervals.count {
                startInterval(position + 1)
            } else if upcoming?.kind == .coolDown {
                beginCoolDown()
            } else if let upcoming {
                start(upcoming, position: nil)
            }
        }
    }

    /// "+1 min" (M2): gives an exercise block or the cool-down one more minute from now or from its
    /// target, whichever is later. Reminders wait until the new target.
    public mutating func extendTarget(by seconds: Int = WorkoutEngine.extraMinute) {
        guard !isFinished, current.kind == .exercise || current.kind == .coolDown else { return }
        current.target = max(current.target, current.elapsed) + seconds
        targetAnnounced = false
        nextReminderAt = .infinity
    }

    public mutating func beginCoolDown() {
        guard !isFinished, current.kind != .coolDown else { return }
        if schedule.coolDown > 0 { start(.coolDown, round: 0) } else { finish() }
    }

    public mutating func pause() { isPaused = true }
    public mutating func resume() { isPaused = false }

    public mutating func finish() {
        guard !isFinished else { return }
        closeCurrent()
        isFinished = true
        isPaused = false
    }

    private mutating func start(_ kind: SegmentKind, round: Int) {
        let target = kind == .warmUp ? schedule.warmUp : schedule.coolDown
        start(PlannedSegment(kind: kind, round: round, target: target), position: nil)
    }

    /// Planned interval `index`, or the first extra run when the plan has none.
    private mutating func startInterval(_ index: Int) {
        if index < intervals.count {
            start(intervals[index], position: index)
        } else {
            start(PlannedSegment(kind: .run, round: 1, target: schedule.extraRun), position: nil)
        }
    }

    private mutating func start(_ segment: PlannedSegment, position: Int?) {
        closeCurrent()
        current = ActiveSegment(kind: segment.kind, round: segment.round, target: segment.target)
        self.position = position
        targetAnnounced = false
        nextReminderAt = .infinity
    }

    private mutating func closeCurrent() {
        guard current.elapsed > 0 else { return }
        completed.append(SegmentRecord(kind: current.kind, round: current.round, target: current.target, actual: current.elapsed))
    }
}
