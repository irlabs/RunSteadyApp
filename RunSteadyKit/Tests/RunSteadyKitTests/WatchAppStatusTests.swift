import Testing
@testable import RunSteadyKit

@Suite struct WatchAppStatusTests {
    private let phone = AppVersion(version: "1.1", build: "261116.1530", syncProtocol: 2)

    @Test func notInstalledWinsOverAnyStaleReport() {
        let watch = AppVersion(version: "1.1", build: "261116.1530", syncProtocol: SyncProtocol.current)
        #expect(WatchAppStatus.evaluate(phone: phone, watch: watch, watchAppInstalled: false) == .notInstalled)
        #expect(WatchAppStatus.evaluate(phone: phone, watch: nil, watchAppInstalled: false) == .notInstalled)
    }

    @Test func installedButSilentIsUnknown() {
        #expect(WatchAppStatus.evaluate(phone: phone, watch: nil, watchAppInstalled: true) == .unknown)
    }

    @Test func sameBuildIsUpToDate() {
        let watch = AppVersion(version: "1.1", build: "261116.1530", syncProtocol: SyncProtocol.current)
        #expect(WatchAppStatus.evaluate(phone: phone, watch: watch, watchAppInstalled: true) == .upToDate)
    }

    @Test func olderBuildWithCompatibleProtocolDiffers() {
        let watch = AppVersion(version: "1.0", build: "261110.0900", syncProtocol: SyncProtocol.minimumWatch)
        #expect(WatchAppStatus.evaluate(phone: phone, watch: watch, watchAppInstalled: true) == .differs(watch: watch))
    }

    /// A watch built from newer code than the phone (e.g. installed from the watch scheme after an edit).
    @Test func newerBuildDiffersToo() {
        let watch = AppVersion(version: "1.1", build: "261121.085727", syncProtocol: SyncProtocol.current)
        #expect(WatchAppStatus.evaluate(phone: phone, watch: watch, watchAppInstalled: true) == .differs(watch: watch))
    }

    @Test func protocolBelowMinimumIsTooOld() {
        let watch = AppVersion(version: "0.9", build: "261101.0900", syncProtocol: SyncProtocol.minimumWatch - 1)
        #expect(WatchAppStatus.evaluate(phone: phone, watch: watch, watchAppInstalled: true) == .tooOld(watch: watch))
    }

    /// The server files anything else under "unknown" (server/…/usage.py).
    @Test func headerNamesVersionAndBuild() {
        #expect(AppVersion(version: "0.8.9", build: "261222.181500").header == "0.8.9+261222.181500")
    }
}

/// M5: blocks changed the plan and run payloads.
@Suite struct SyncProtocolTests {
    /// T5: the 10-week plan changed what a week number means; an older watch would run the wrong week.
    @Test func theTenWeekPlanNeedsProtocolThree() {
        #expect(SyncProtocol.current >= 3)
        #expect(SyncProtocol.minimumWatch == 3)
        let old = AppVersion(version: "0.8.8", build: "261218.1200", syncProtocol: 2)
        let phone = AppVersion(version: "0.9", build: "261215.1200")
        #expect(WatchAppStatus.evaluate(phone: phone, watch: old, watchAppInstalled: true) == .tooOld(watch: old))
    }
}
