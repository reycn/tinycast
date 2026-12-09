import Foundation

struct AppAutoQuitProcess: Hashable, Sendable {
    let bundleID: String
    let processID: Int32
    let launchDate: Date
}

struct AppAutoQuitObservation: Sendable {
    let process: AppAutoQuitProcess
    let isFrontmost: Bool
    let hasVisibleOrdinaryWindow: Bool

    var isEligible: Bool {
        !isFrontmost && !hasVisibleOrdinaryWindow
    }
}

/// Tracks continuous awake eligibility without reading AppKit state.
struct AppAutoQuitPolicy: Sendable {
    static let inactivityInterval: Duration = .seconds(5 * 60)

    private enum State: Sendable {
        case waiting(until: ContinuousClock.Instant)
        case quitRequested
    }

    private(set) var optedInBundleIDs: Set<String> = []
    private var states: [AppAutoQuitProcess: State] = [:]

    init(bundleIDs: Set<String> = []) {
        setOptedIn(bundleIDs)
    }

    mutating func setOptedIn(_ bundleIDs: Set<String>) {
        optedInBundleIDs = bundleIDs.filter(Self.canMonitor(bundleID:))
        states = states.filter { optedInBundleIDs.contains($0.key.bundleID) }
    }

    mutating func reset() {
        states.removeAll()
    }

    mutating func didActivate(_ pid: Int32) {
        states = states.filter { $0.key.processID != pid }
    }

    mutating func requests(
        for observations: [AppAutoQuitObservation], now: ContinuousClock.Instant
    ) -> [AppAutoQuitProcess] {
        let eligible = Set(observations.lazy.filter { $0.isEligible }.map(\.process))
        states = states.filter { eligible.contains($0.key) }

        var requests: [AppAutoQuitProcess] = []
        for process in eligible where optedInBundleIDs.contains(process.bundleID) {
            switch states[process] {
            case nil:
                states[process] = .waiting(until: now + Self.inactivityInterval)
            case .waiting(let deadline) where now >= deadline:
                states[process] = .quitRequested
                requests.append(process)
            default:
                break
            }
        }
        return requests
    }

    static func canMonitor(bundleID: String) -> Bool {
        guard !bundleID.isEmpty, bundleID != finderBundleID else { return false }
        return bundleID != ownBundlePrefix && !bundleID.hasPrefix(ownBundlePrefix + ".")
    }

    private static let finderBundleID = "com.apple.finder"
    private static let ownBundlePrefix = "com.abueammar.tinycast"
}
