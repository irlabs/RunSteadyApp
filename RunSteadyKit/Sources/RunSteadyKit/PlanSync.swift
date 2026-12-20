import Foundation

/// Holds the latest value until someone listens (G8). WatchConnectivity can deliver the phone's plan
/// while the watch app is still launching, before its model has set a handler; without this the plan
/// was dropped and the watch kept running the previous one.
@MainActor
public final class Inbox<Value> {
    private var waiting: Value?

    /// Setting a handler hands over the value that is waiting, if any.
    public var handler: ((Value) -> Void)? {
        didSet {
            guard let handler, let value = waiting else { return }
            waiting = nil
            handler(value)
        }
    }

    nonisolated public init() {}

    /// Straight to the handler, or kept (latest wins) until there is one.
    public func receive(_ value: Value) {
        if let handler { handler(value) } else { waiting = value }
    }
}

/// The plan the watch holds, as it reports it back to the phone (G9).
public struct PlanReceipt: Codable, Hashable, Sendable {
    public var plan: ActivePlan
    /// `PlanInfo.decidedAt` of that plan; nil when the phone sent none.
    public var decidedAt: Date?
    /// When the watch reported this (watch clock).
    public var reportedAt: Date
    /// T4: the watch picked this session itself after a run, with the same rules, before the phone decided.
    public var pickedOnWatch: Bool?

    public init(plan: ActivePlan, decidedAt: Date?, reportedAt: Date, pickedOnWatch: Bool? = nil) {
        self.plan = plan
        self.decidedAt = decidedAt
        self.reportedAt = reportedAt
        self.pickedOnWatch = pickedOnWatch
    }

    /// Same session and same decision. Dates within a second, as they travel through storage and JSON.
    public func matches(plan: ActivePlan, decidedAt: Date) -> Bool {
        guard plan == self.plan, let mine = self.decidedAt else { return false }
        return abs(mine.timeIntervalSince(decidedAt)) < 1
    }
}

/// T4: whose plan the watch runs next: the phone's, or its own fold over its own runs.
public enum WatchPlanSource {
    /// The watch ran after the phone last decided: it folds its own runs with the same rules (no check-ins). The
    /// phone's plan wins again once the phone decides after the watch's last run. A manual schedule always stays.
    public static func watchDecides(plan: ActivePlan, lastRunEnd: Date?, phoneDecidedAt: Date?) -> Bool {
        guard !plan.isManual, let lastRunEnd else { return false }
        return (phoneDecidedAt ?? .distantPast) < lastRunEnd
    }

    /// A plan from the phone replaces another session the watch picked itself ("Updated from iPhone") when the
    /// phone decided at or after the watch's last run.
    public static func replacesPick(_ picked: ActivePlan?, with received: ActivePlan, decidedAt: Date?,
                                    lastRunEnd: Date?, now: Date = .now) -> Bool {
        guard let picked, picked != received else { return false }
        return (decidedAt ?? .distantPast) >= (lastRunEnd ?? now)
    }
}

/// What Today says about the next session on the watch (G9).
public enum WatchPlanStatus: Equatable, Sendable {
    /// The watch hasn't reported a plan (an older watch build, or never opened): claim nothing.
    case unknown
    /// The watch holds this plan.
    case onWatch
    /// Sent, and the watch hasn't reported since.
    case sending
    /// Still no report a minute after the send (H11). The closed watch app is woken for plans only
    /// now and then; it always picks up the latest one when it is opened.
    case whenOpened
    /// The watch reported after the send, still with another plan.
    case older(ActivePlan)
    /// T4: after a run the watch moved on by itself, to another session than this phone's plan (the check-in
    /// decides; the phone's plan wins once it's sent).
    case pickedOnWatch(ActivePlan)

    /// - Parameters:
    ///   - decidedAt: when the phone set or kept `plan`.
    ///   - sentAt: when this phone app last sent it; nil when it hasn't since launch.
    public static func evaluate(plan: ActivePlan, decidedAt: Date, watch: PlanReceipt?, sentAt: Date?,
                                now: Date = .now) -> WatchPlanStatus {
        guard let watch else { return .unknown }
        if watch.matches(plan: plan, decidedAt: decidedAt) { return .onWatch }
        let since = max(sentAt ?? decidedAt, decidedAt)
        if watch.reportedAt > since {
            if watch.pickedOnWatch == true { return watch.plan == plan ? .onWatch : .pickedOnWatch(watch.plan) }
            return .older(watch.plan)
        }
        return now.timeIntervalSince(since) >= patience ? .whenOpened : .sending
    }

    /// How long "Sending to your watch…" may show before it becomes `whenOpened` (H11).
    public static let patience: TimeInterval = 60
}
