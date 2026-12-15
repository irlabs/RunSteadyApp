import Foundation

public enum SegmentKind: String, Codable, Sendable, CaseIterable {
    case warmUp, run, walk, coolDown
    /// A free exercise block (M1): playground strength, tabata… Soft-timed, never counted as running.
    case exercise

    public var title: String {
        switch self {
        case .warmUp: "Warm-up"
        case .run: "Run"
        case .walk: "Walk"
        case .coolDown: "Cool-down"
        case .exercise: "Exercise"
        }
    }
}

public struct PlannedSegment: Hashable, Sendable {
    public let kind: SegmentKind
    /// 1-based round for runs (counted across blocks); a walk or exercise has the round of the run
    /// before it. 0 for warm-up and cool-down.
    public let round: Int
    public let target: Int
}

/// One part of a session between warm-up and cool-down (M1).
public enum Block: Hashable, Sendable {
    /// `rounds` runs, each followed by a walk. The last run of the session has no walk after it
    /// (the cool-down follows), and neither has a run that an exercise block follows.
    case runWalk(rounds: Int, run: Int, walk: Int)
    /// Free exercise, soft-timed and open-ended. It is the break: the walk before it drops.
    case exercise(target: Int)

    public var isExercise: Bool {
        if case .exercise = self { true } else { false }
    }

    /// e.g. "2 × 5 min run / 2 min walk", "8 min continuous run", "5 min exercise"
    public var summary: String {
        switch self {
        case let .runWalk(rounds, run, walk):
            if walk == 0 {
                return rounds == 1 ? "\(Format.minutes(run)) continuous run" : "\(rounds) × \(Format.minutes(run)) run"
            }
            return "\(rounds) × \(Format.minutes(run)) run / \(Format.minutes(walk)) walk"
        case let .exercise(target):
            return "\(Format.minutes(target)) exercise"
        }
    }

    /// The short form inside a mixed session: "2 × 5 min / 2 min", "8 min", "5 min exercise".
    var shortSummary: String {
        switch self {
        case let .runWalk(rounds, run, walk):
            let runs = rounds == 1 ? Format.minutes(run) : "\(rounds) × \(Format.minutes(run))"
            return walk > 0 && rounds > 1 ? runs + " / \(Format.minutes(walk))" : runs
        case .exercise:
            return summary
        }
    }
}

extension Block: Codable {
    private enum CodingKeys: String, CodingKey { case kind, rounds, run, walk, target }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "exercise":
            self = .exercise(target: try c.decode(Int.self, forKey: .target))
        default:
            self = .runWalk(rounds: try c.decode(Int.self, forKey: .rounds), run: try c.decode(Int.self, forKey: .run),
                            walk: try c.decode(Int.self, forKey: .walk))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .runWalk(rounds, run, walk):
            try c.encode("runWalk", forKey: .kind)
            try c.encode(rounds, forKey: .rounds)
            try c.encode(run, forKey: .run)
            try c.encode(walk, forKey: .walk)
        case let .exercise(target):
            try c.encode("exercise", forKey: .kind)
            try c.encode(target, forKey: .target)
        }
    }
}

/// A session: warm-up, then blocks (run-walk intervals, exercise), then cool-down (M1). Old schedules
/// are one run-walk block, and old stored or synced data (`run`/`walk`/`rounds`) decodes into that.
/// Rounds count runs across all blocks. All durations in seconds.
public struct Schedule: Hashable, Sendable {
    public var name: String
    public var warmUp: Int
    public var blocks: [Block]
    public var coolDown: Int

    public init(name: String, warmUp: Int, blocks: [Block], coolDown: Int) {
        self.name = name
        self.warmUp = warmUp
        self.blocks = blocks
        self.coolDown = coolDown
    }

    /// One run-walk block, the shape every schedule had before M1.
    public init(name: String, warmUp: Int, run: Int, walk: Int, rounds: Int, coolDown: Int) {
        self.init(name: name, warmUp: warmUp, blocks: [.runWalk(rounds: rounds, run: run, walk: walk)], coolDown: coolDown)
    }

    /// Run, walk and exercise segments between warm-up and cool-down, in order.
    public var intervalSegments: [PlannedSegment] {
        var result: [PlannedSegment] = []
        var round = 0
        for block in blocks {
            switch block {
            case let .runWalk(rounds, run, walk):
                for _ in 0..<max(0, rounds) {
                    round += 1
                    result.append(PlannedSegment(kind: .run, round: round, target: run))
                    if walk > 0 { result.append(PlannedSegment(kind: .walk, round: round, target: walk)) }
                }
            case let .exercise(target):
                // The exercise is the break: the walk before it drops.
                if result.last?.kind == .walk { result.removeLast() }
                result.append(PlannedSegment(kind: .exercise, round: round, target: target))
            }
        }
        // No walk after the last run: the cool-down follows (G7).
        if result.last?.kind == .walk { result.removeLast() }
        return result.filter { $0.target > 0 }
    }

    public var plannedSegments: [PlannedSegment] {
        ([PlannedSegment(kind: .warmUp, round: 0, target: warmUp)] + intervalSegments
            + [PlannedSegment(kind: .coolDown, round: 0, target: coolDown)]).filter { $0.target > 0 }
    }

    private func total(_ kind: SegmentKind) -> Int {
        intervalSegments.filter { $0.kind == kind }.reduce(0) { $0 + $1.target }
    }

    public var totalSeconds: Int { plannedSegments.reduce(0) { $0 + $1.target } }
    /// Planned runs across all blocks.
    public var rounds: Int { runWalkBlocks.reduce(0) { $0 + max(0, $1.rounds) } }
    public var totalRunSeconds: Int { runWalkBlocks.reduce(0) { $0 + max(0, $1.rounds) * $1.run } }
    /// The planned walk breaks (none after the last run, none before an exercise).
    public var totalWalkSeconds: Int { total(.walk) }
    public var totalExerciseSeconds: Int { total(.exercise) }

    /// The run-walk blocks, in order.
    public var runWalkBlocks: [(rounds: Int, run: Int, walk: Int)] {
        blocks.compactMap { if case let .runWalk(rounds, run, walk) = $0 { (rounds, run, walk) } else { nil } }
    }

    public var hasExercise: Bool { blocks.contains(where: \.isExercise) }
    /// More than one block: a mix or an exercise block.
    public var isMixed: Bool { blocks.count > 1 }

    /// The longest planned run.
    public var longestRun: Int { runWalkBlocks.filter { $0.rounds > 0 }.map(\.run).max() ?? 0 }

    /// Extra rounds past the plan repeat the last run-walk block.
    public var extraRun: Int { runWalkBlocks.last?.run ?? 0 }
    public var extraWalk: Int { runWalkBlocks.last?.walk ?? 0 }

    /// Target of planned run `round` (1-based), nil past the plan.
    public func runTarget(round: Int) -> Int? {
        intervalSegments.first { $0.kind == .run && $0.round == round }?.target
    }

    /// Target of the planned walk after run `round`, nil when there is none.
    public func walkTarget(round: Int) -> Int? {
        intervalSegments.first { $0.kind == .walk && $0.round == round }?.target
    }

    /// The segments as recorded, with the walk after the last run counted as cool-down (G7).
    /// The watch still offers a walk after the last planned run; when no run follows it, that walk
    /// adds to the cool-down, or becomes the cool-down when the run ended without one. A walk that
    /// another run follows stays: it belongs to the extra round. Safe to apply more than once.
    public func mergingClosingWalk(_ segments: [SegmentRecord]) -> [SegmentRecord] {
        guard let lastRun = segments.lastIndex(where: { $0.kind == .run }),
              segments[lastRun].round >= rounds,
              lastRun + 1 < segments.count, segments[lastRun + 1].kind == .walk else { return segments }
        var result = segments
        let walk = result.remove(at: lastRun + 1)
        if let coolDown = result.firstIndex(where: { $0.kind == .coolDown }) {
            result[coolDown].actual += walk.actual
        } else {
            result.append(SegmentRecord(kind: .coolDown, round: 0, target: coolDown, actual: walk.actual))
        }
        return result
    }

    /// One block: "5 × 3 min run / 2 min walk". A mix: "2 × 5 min / 2 min, then 2 × 8 min / 3 min".
    /// Single runs with walks between: "15 min run / 5 min walk / 20 min run".
    public var summary: String {
        guard blocks.count > 1 else { return blocks.first?.summary ?? "No intervals" }
        if !hasExercise, runWalkBlocks.allSatisfy({ $0.rounds == 1 }) {
            return intervalSegments.map { "\(Format.minutes($0.target)) \($0.kind == .run ? "run" : "walk")" }
                .joined(separator: " / ")
        }
        return blocks.map(\.shortSummary).joined(separator: ", then ")
    }
}

extension Schedule: Codable {
    private enum CodingKeys: String, CodingKey { case name, warmUp, blocks, coolDown, run, walk, rounds }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        warmUp = try c.decode(Int.self, forKey: .warmUp)
        coolDown = try c.decode(Int.self, forKey: .coolDown)
        if let blocks = try c.decodeIfPresent([Block].self, forKey: .blocks) {
            self.blocks = blocks
        } else {
            // Before M1: one run-walk block.
            blocks = [.runWalk(rounds: try c.decode(Int.self, forKey: .rounds), run: try c.decode(Int.self, forKey: .run),
                               walk: try c.decode(Int.self, forKey: .walk))]
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(warmUp, forKey: .warmUp)
        try c.encode(blocks, forKey: .blocks)
        try c.encode(coolDown, forKey: .coolDown)
    }
}

public struct SegmentRecord: Codable, Hashable, Sendable, Identifiable {
    public var id = UUID()
    public var kind: SegmentKind
    public var round: Int
    public var target: Int
    public var actual: Int

    public init(kind: SegmentKind, round: Int, target: Int, actual: Int) {
        self.kind = kind
        self.round = round
        self.target = target
        self.actual = actual
    }

    public var overrun: Int { max(0, actual - target) }

    public static func == (a: Self, b: Self) -> Bool {
        a.kind == b.kind && a.round == b.round && a.target == b.target && a.actual == b.actual
    }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(kind); hasher.combine(round); hasher.combine(target); hasher.combine(actual)
    }
}

public enum Feeling: String, Codable, Sendable, CaseIterable {
    case great, okay, tough
    public var title: String {
        switch self {
        case .great: "Great"
        case .okay: "Okay"
        case .tough: "Tough"
        }
    }
}

public enum PainLevel: String, Codable, Sendable, CaseIterable {
    case none, mild, painful
    public var title: String {
        switch self {
        case .none: "No issues"
        case .mild: "A little sore"
        case .painful: "Painful"
        }
    }
}

/// Why a run differed from the schedule, answered with a tap in the check-in.
public enum DeviationReason: String, Codable, Sendable, CaseIterable {
    case traffic, terrain, withSomeone, feltGood
    case neededRest, discomfort

    public enum Category: Sendable { case incidental, physical }

    /// Incidental reasons never count toward rules; physical ones do.
    public var category: Category {
        switch self {
        case .traffic, .terrain, .withSomeone, .feltGood: .incidental
        case .neededRest, .discomfort: .physical
        }
    }

    public var isPhysical: Bool { category == .physical }

    public var title: String {
        switch self {
        case .traffic: "Traffic"
        case .terrain: "Hill or terrain"
        case .withSomeone: "Ran with someone"
        case .feltGood: "Felt good"
        case .neededRest: "Needed the rest"
        case .discomfort: "Discomfort"
        }
    }
}

public struct CheckIn: Codable, Hashable, Sendable {
    public var feeling: Feeling
    public var comfortable: Bool
    public var knee: PainLevel
    public var note: String?
    public var date: Date
    /// Reasons per `Deviation.id`. Optional so check-ins stored before this field still decode.
    public var reasons: [Deviation.ID: DeviationReason]?
    /// How hard the run felt, 1–10 (`Effort`). Optional so older check-ins still decode.
    public var effort: Int?

    public init(feeling: Feeling, comfortable: Bool, knee: PainLevel, note: String? = nil, date: Date = .now) {
        self.feeling = feeling
        self.comfortable = comfortable
        self.knee = knee
        self.note = note
        self.date = date
    }
}

/// A finished session as recorded on the watch.
public struct SessionRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var startedAt: Date
    public var schedule: Schedule
    /// Position in the automatic plan; nil when the session used a manual schedule.
    public var stageIndex: Int?
    public var sessionInStage: Int?
    public var segments: [SegmentRecord]
    public var distanceMeters: Double
    public var averageHeartRate: Double?
    /// A synthetic record from the watch's diagnostics screen. The phone never stores it.
    /// Optional so records from older watch builds still decode.
    public var isTest: Bool?

    public init(
        id: UUID = UUID(), startedAt: Date, schedule: Schedule, stageIndex: Int?, sessionInStage: Int?,
        segments: [SegmentRecord], distanceMeters: Double, averageHeartRate: Double?, isTest: Bool? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.schedule = schedule
        self.stageIndex = stageIndex
        self.sessionInStage = sessionInStage
        self.segments = segments
        self.distanceMeters = distanceMeters
        self.averageHeartRate = averageHeartRate
        self.isTest = isTest
    }

    public var isTestRun: Bool { isTest == true }

    public var duration: Int { segments.reduce(0) { $0 + $1.actual } }
    public var roundsDone: Int { segments.filter { $0.kind == .run }.count }
    public var extraRounds: Int { max(0, roundsDone - schedule.rounds) }
    public var completedPlannedRounds: Bool { roundsDone >= schedule.rounds }
    public var totalOverrun: Int { segments.reduce(0) { $0 + $1.overrun } }
    public var runSeconds: Int { segments.filter { $0.kind == .run }.reduce(0) { $0 + $1.actual } }
    /// Time in exercise blocks. Never counts as running.
    public var exerciseSeconds: Int { segments.filter { $0.kind == .exercise }.reduce(0) { $0 + $1.actual } }
    public var paceSecondsPerKm: Double? {
        distanceMeters > 10 ? Double(duration) / (distanceMeters / 1000) : nil
    }
}

public enum Format {
    /// 65 -> "1:05", 3725 -> "1:02:05"
    public static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let (h, m, sec) = (s / 3600, (s % 3600) / 60, s % 60)
        return h > 0
            ? "\(h):" + String(format: "%02d:%02d", m, sec)
            : "\(m):" + String(format: "%02d", sec)
    }

    /// Pace in min/km, e.g. "7:42".
    public static func pace(secondsPerKm: Double?) -> String {
        guard let p = secondsPerKm, p.isFinite, p > 0, p < 3600 else { return "–:––" }
        return clock(Int(p.rounded()))
    }

    /// The big watch time (F2): counts down to "0:00" at the target, then up from "+0:01".
    public static func segmentClock(target: Int, elapsed: Int) -> String {
        elapsed <= target ? clock(target - elapsed) : "+" + clock(elapsed - target)
    }

    public static func km(meters: Double) -> String {
        String(format: "%.2f", meters / 1000)
    }

    /// 120 -> "2 min", 90 -> "1:30 min", 45 -> "45 s"
    public static func minutes(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) s" }
        return seconds % 60 == 0 ? "\(seconds / 60) min" : "\(clock(seconds)) min"
    }
}
