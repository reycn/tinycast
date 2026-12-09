import AppKit

@MainActor
final class AppAutoQuitMonitor {
    private let workspace = NSWorkspace.shared
    private var policy = AppAutoQuitPolicy()
    private var timer: Timer?
    private var observers: [NotificationCenter.ObservationToken] = []
    private var asleep = false
    private var sessionActive = true

    nonisolated static func canMonitor(bundleID: String) -> Bool {
        bundleID != Bundle.main.bundleIdentifier && AppAutoQuitPolicy.canMonitor(bundleID: bundleID)
    }

    func update(bundleIDs: Set<String>) {
        policy.setOptedIn(bundleIDs.filter(Self.canMonitor(bundleID:)))
        guard !policy.optedInBundleIDs.isEmpty else { return stop() }
        if observers.isEmpty { observeWorkspace() }
        resumeIfActive()
    }

    func stop() {
        pause()
        for observer in observers { workspace.notificationCenter.removeObserver(observer) }
        observers.removeAll()
        policy.setOptedIn([])
        asleep = false
        sessionActive = true
    }

    private func observeWorkspace() {
        let center = workspace.notificationCenter
        observers = [
            center.addObserver(of: workspace, for: NSWorkspace.DidActivateApplicationMessage.self) { [weak self] in
                self?.policy.didActivate($0.application.processIdentifier)
            },
            center.addObserver(of: workspace, for: NSWorkspace.WillSleepMessage.self) { [weak self] _ in
                self?.asleep = true
                self?.pause()
            },
            center.addObserver(of: workspace, for: NSWorkspace.DidWakeMessage.self) { [weak self] _ in
                self?.asleep = false
                self?.resumeIfActive()
            },
            center.addObserver(of: workspace, for: NSWorkspace.SessionDidResignActiveMessage.self) { [weak self] _ in
                self?.sessionActive = false
                self?.pause()
            },
            center.addObserver(of: workspace, for: NSWorkspace.SessionDidBecomeActiveMessage.self) { [weak self] _ in
                self?.sessionActive = true
                self?.resumeIfActive()
            }
        ]
    }

    private func pause() {
        timer?.invalidate()
        timer = nil
        policy.reset()
    }

    private func resumeIfActive() {
        guard !asleep, sessionActive else { return }
        if timer == nil {
            let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.evaluate() }
            }
            timer.tolerance = 2
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        evaluate()
    }

    private func evaluate() {
        guard timer != nil else { return }
        let apps = workspace.runningApplications.filter {
            guard let bundleID = $0.bundleIdentifier else { return false }
            return policy.optedInBundleIDs.contains(bundleID) && !$0.isTerminated
        }
        guard !apps.isEmpty, let frontmost = workspace.frontmostApplication,
            let visible = visibleWindowOwners()
        else { return policy.reset() }

        let observations = apps.compactMap { app -> AppAutoQuitObservation? in
            guard let bundleID = app.bundleIdentifier, let launchDate = app.launchDate else { return nil }
            let pid = app.processIdentifier
            return AppAutoQuitObservation(
                process: AppAutoQuitProcess(bundleID: bundleID, processID: pid, launchDate: launchDate),
                isFrontmost: app.isActive || pid == frontmost.processIdentifier,
                hasVisibleOrdinaryWindow: visible.contains(pid))
        }
        for process in policy.requests(for: observations, now: .now) {
            guard let current = workspace.frontmostApplication,
                let app = apps.first(where: { $0.processIdentifier == process.processID }),
                !app.isTerminated, !app.isActive,
                current.processIdentifier != process.processID
            else { continue }
            app.terminate()
        }
    }

    private func visibleWindowOwners() -> Set<pid_t>? {
        guard let numbers = NSWindow.windowNumbers(options: [.allApplications, .allSpaces]),
            let windows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
        else { return nil }

        let visible = Set(numbers.map(\.uint32Value))
        return Set(windows.compactMap { window in
            guard let id = window[kCGWindowNumber as String] as? CGWindowID, visible.contains(id),
                let level = window[kCGWindowLayer as String] as? Int,
                (0..<NSWindow.Level.mainMenu.rawValue).contains(level),
                (window[kCGWindowAlpha as String] as? Double ?? 1) > 0
            else { return nil }
            return window[kCGWindowOwnerPID as String] as? pid_t
        })
    }
}
