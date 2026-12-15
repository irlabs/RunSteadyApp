import Testing
@testable import RunSteadyKit

@Suite struct WatchAppStatusTests {
    private let phone = AppVersion(version: "1.1", build: "261116.1530", syncProtocol: 2)

    @Test func notInstalledWinsOverAnyStaleReport() {
        let watch = AppVersion(version: "1.1", build: "261116.1530", syncProtocol: 2)
        #expect(WatchAppStatus.evaluate(phone: phone, watch: watch, watchAppInstalled: false) == .notInstalled)
        #expect(WatchAppStatus.evaluate(phone: phone, watch: nil, watchAppInstalled: false) == .notInstalled)
    }

    @Test func installedButSilentIsUnknown() {
        #expect(WatchAppStatus.evaluate(phone: phone, watch: nil, watchAppInstalled: true) == .unknown)
    }

    @Test func sameBuildIsUpToDate() {
        let watch = AppVersion(version: "1.1", build: "261116.1530", syncProtocol: 2)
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
}

/// M5: blocks changed the plan and run payloads.
@Suite struct SyncProtocolTests {
    @Test func blocksNeedProtocolTwo() {
        #expect(SyncProtocol.current >= 2)
        #expect(SyncProtocol.minimumWatch == 2)
        let old = AppVersion(version: "0.8.7", build: "261209.1200", syncProtocol: 1)
        let phone = AppVersion(version: "0.9", build: "261215.1200")
        #expect(WatchAppStatus.evaluate(phone: phone, watch: old, watchAppInstalled: true) == .tooOld(watch: old))
    }
}
