import Foundation
import Testing

@testable import Tinycast

struct AppAutoQuitTests {
    private static let start = ContinuousClock.Instant.now

    @Test(arguments: [
        ("", false),
        ("com.apple.finder", false),
        ("com.abueammar.tinycast", false),
        ("com.abueammar.tinycast.dev", false),
        ("com.example.menu-bar-helper", true)
    ])
    func exclusionsAndAccessoryAppsFollowBundlePolicy(_ bundleID: String, _ expected: Bool) {
        #expect(AppAutoQuitMonitor.canMonitor(bundleID: bundleID) == expected)
    }

    @Test func backgroundWithoutAWindowStartsARearmableFiveMinuteInterval() {
        var policy = AppAutoQuitPolicy(bundleIDs: ["com.example.editor"])
        let process = Self.process()
        let observation = AppAutoQuitObservation(
            process: process, isFrontmost: false, hasVisibleOrdinaryWindow: false)

        #expect(policy.requests(for: [observation], now: Self.start).isEmpty)
        #expect(policy.requests(for: [observation], now: Self.start + .seconds(299)).isEmpty)
        #expect(policy.requests(for: [observation], now: Self.start + .seconds(300)) == [process])
        #expect(policy.requests(for: [observation], now: Self.start + .seconds(600)).isEmpty)
    }

    @Test func activationOrWindowVisibilityClearsTheInterval() {
        var policy = AppAutoQuitPolicy(bundleIDs: ["com.example.editor"])
        let process = Self.process()
        let background = AppAutoQuitObservation(
            process: process, isFrontmost: false, hasVisibleOrdinaryWindow: false)
        let frontmost = AppAutoQuitObservation(
            process: process, isFrontmost: true, hasVisibleOrdinaryWindow: false)
        let visible = AppAutoQuitObservation(
            process: process, isFrontmost: false, hasVisibleOrdinaryWindow: true)

        _ = policy.requests(for: [background], now: Self.start)
        _ = policy.requests(for: [frontmost], now: Self.start + .seconds(120))
        _ = policy.requests(for: [background], now: Self.start + .seconds(300))
        #expect(policy.requests(for: [background], now: Self.start + .seconds(600)) == [process])

        _ = policy.requests(for: [visible], now: Self.start + .seconds(700))
        _ = policy.requests(for: [background], now: Self.start + .seconds(800))
        #expect(policy.requests(for: [background], now: Self.start + .seconds(1_099)).isEmpty)
        #expect(policy.requests(for: [background], now: Self.start + .seconds(1_100)) == [process])
    }

    @Test func sleepResetsTheCountdown() {
        var policy = AppAutoQuitPolicy(bundleIDs: ["com.example.editor"])
        let process = Self.process()
        let observation = AppAutoQuitObservation(
            process: process, isFrontmost: false, hasVisibleOrdinaryWindow: false)

        _ = policy.requests(for: [observation], now: Self.start)
        policy.reset()
        #expect(policy.requests(for: [observation], now: Self.start + .seconds(300)).isEmpty)
        #expect(policy.requests(for: [observation], now: Self.start + .seconds(600)) == [process])
    }

    @Test func aReusedPIDWithANewLaunchDateStartsFresh() {
        var policy = AppAutoQuitPolicy(bundleIDs: ["com.example.editor"])
        let old = Self.process(launchDate: Date(timeIntervalSinceReferenceDate: 0))
        let replacement = Self.process(launchDate: Date(timeIntervalSinceReferenceDate: 500))
        let oldObservation = AppAutoQuitObservation(
            process: old, isFrontmost: false, hasVisibleOrdinaryWindow: false)
        let replacementObservation = AppAutoQuitObservation(
            process: replacement, isFrontmost: false, hasVisibleOrdinaryWindow: false)

        _ = policy.requests(for: [oldObservation], now: Self.start)
        #expect(
            policy.requests(
                for: [replacementObservation], now: Self.start + .seconds(300))
                .isEmpty)
        #expect(
            policy.requests(
                for: [replacementObservation], now: Self.start + .seconds(600))
                == [replacement])
    }

    @Test func disablingAndReenablingStartsAFreshCountdown() {
        let app = Self.process()
        let idle = AppAutoQuitObservation(process: app, isFrontmost: false, hasVisibleOrdinaryWindow: false)
        var policy = AppAutoQuitPolicy(bundleIDs: [app.bundleID])
        _ = policy.requests(for: [idle], now: Self.start)
        policy.setOptedIn([])
        #expect(policy.requests(for: [idle], now: Self.start + .seconds(300)).isEmpty)
        policy.setOptedIn([app.bundleID])
        #expect(policy.requests(for: [idle], now: Self.start + .seconds(301)).isEmpty)
        #expect(policy.requests(for: [idle], now: Self.start + .seconds(601)) == [app])
    }

    @Test func activationBetweenPollsResetsTheCountdown() {
        let app = Self.process()
        let idle = AppAutoQuitObservation(process: app, isFrontmost: false, hasVisibleOrdinaryWindow: false)
        var policy = AppAutoQuitPolicy(bundleIDs: [app.bundleID])
        _ = policy.requests(for: [idle], now: Self.start)
        policy.didActivate(app.processID)
        #expect(policy.requests(for: [idle], now: Self.start + .seconds(300)).isEmpty)
        #expect(policy.requests(for: [idle], now: Self.start + .seconds(600)) == [app])
    }

    @Test func onlyAnExplicitBundleIDCanProduceARequest() {
        var policy = AppAutoQuitPolicy(bundleIDs: ["com.example.editor"])
        let helper = AppAutoQuitProcess(
            bundleID: "com.example.editor.helper", processID: 42,
            launchDate: Date(timeIntervalSinceReferenceDate: 0))
        let observation = AppAutoQuitObservation(
            process: helper, isFrontmost: false, hasVisibleOrdinaryWindow: false)

        _ = policy.requests(for: [observation], now: Self.start)
        #expect(
            policy.requests(
                for: [observation], now: Self.start + .seconds(600)).isEmpty)
    }

    private static func process(
        bundleID: String = "com.example.editor",
        launchDate: Date = Date(timeIntervalSinceReferenceDate: 0)
    ) -> AppAutoQuitProcess {
        AppAutoQuitProcess(bundleID: bundleID, processID: 42, launchDate: launchDate)
    }
}
