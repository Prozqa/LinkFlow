import AppKit
import Darwin

enum ManagedPreference {
    private static let key = "managedProfile"
    static var profile: String? {
        guard let value = UserDefaults.standard.string(forKey: key), Policy.isProfileName(value) else {
            return nil
        }
        return value
    }
    static var enabled: Bool { profile != nil }
    static func select(_ name: String?) {
        guard let name, Policy.isProfileName(name) else {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        UserDefaults.standard.set(name, forKey: key)
    }
}

extension WindowMemory.Session {
    init(_ app: NSRunningApplication, source: ChromeSource) {
        // NSRunningApplication may not have a launchDate for externally launched Chrome.
        var info = proc_bsdinfo()
        let n = Int32(MemoryLayout<proc_bsdinfo>.size)
        let began: Date?
        if proc_pidinfo(app.processIdentifier, PROC_PIDTBSDINFO, 0, &info, n) == n
            && info.pbi_start_tvsec > 0
        {
            began = Date(
                timeIntervalSince1970: Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6)
        } else {
            began = app.launchDate
        }
        self.init(pid: app.processIdentifier, started: began, source: source)
    }
}

@MainActor
final class FocusTracker: NSObject {
    private(set) var memory = WindowMemory()
    private var loop: Task<Void, Never>?
    private var observing = false
    private var reconcileLoop: Task<Void, Never>?
    private var frontPID: pid_t?
    private(set) var readFailure: Issue?
    private(set) var needsAccess = false
    var onChange: () -> Void = {}

    func start() {
        needsAccess = false
        if !observing {
            let center = NSWorkspace.shared.notificationCenter
            center.addObserver(
                self, selector: #selector(activated(_:)),
                name: NSWorkspace.didActivateApplicationNotification, object: nil)
            center.addObserver(
                self, selector: #selector(deactivated(_:)),
                name: NSWorkspace.didDeactivateApplicationNotification, object: nil)
            center.addObserver(
                self, selector: #selector(terminated(_:)),
                name: NSWorkspace.didTerminateApplicationNotification, object: nil)
            observing = true
        }
        readFailure = nil
        frontPID = nil
        reconcile()
        onChange()
        if reconcileLoop == nil {
            // Recover from a missed workspace notification. This reads only
            // Chrome activation state and never asks an inactive app for windows.
            reconcileLoop = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 650_000_000)
                    guard let self else { return }
                    self.reconcile()
                }
            }
        }
    }

    func snapshotForLink() -> (WindowMemory, Bool) {
        // Capture at receipt. A different browser may be activated by an
        // earlier URL while this one is still queued.
        reconcile()
        return (memory, !needsAccess && readFailure == nil)
    }

    private func reconcile() {
        let front = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome")
            .first { $0.activationPolicy == .regular && $0.isActive && !$0.isTerminated }
        if let front {
            if frontPID != front.processIdentifier { begin(front) }
        } else if frontPID != nil {
            stop()
        }
    }

    func preferenceChanged() {
        if memory.session?.source == .openClaw || memory.separate {
            loop?.cancel()
            loop = nil
            frontPID = nil
            memory.invalidate()
        }
        reconcile()
        onChange()
    }

    private func chrome(_ note: Notification) -> NSRunningApplication? {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            app.bundleIdentifier == "com.google.Chrome"
        else { return nil }
        return app
    }

    @objc private func activated(_ note: Notification) {
        if let app = chrome(note), app.activationPolicy == .regular, frontPID != app.processIdentifier {
            begin(app)
        }
    }

    @objc private func deactivated(_ note: Notification) {
        guard let app = chrome(note), frontPID == app.processIdentifier else { return }
        stop()
    }

    @objc private func terminated(_ note: Notification) {
        guard let app = chrome(note), memory.session?.pid == app.processIdentifier else { return }
        loop?.cancel()
        loop = nil
        frontPID = nil
        memory.invalidate()
        onChange()
    }

    private func stop(separate: Bool = false) {
        loop?.cancel()
        loop = nil
        if !separate { frontPID = nil }
        memory.leave(separateChrome: separate)
        onChange()
    }

    private func begin(_ app: NSRunningApplication) {
        loop?.cancel()
        frontPID = app.processIdentifier
        readFailure = nil
        needsAccess = false
        guard let source = RegularChrome.activeSource(for: app, enabled: ManagedPreference.enabled) else {
            stop(separate: true)
            return
        }
        let owner = WindowMemory.Session(app, source: source)
        guard owner.started != nil else {
            stop(separate: true)
            return
        }
        memory.activate(owner)
        let generation = memory.generation
        onChange()
        loop = Task { [weak self] in
            let verified = await Task.detached(priority: .userInitiated) {
                guard let actual = RegularChrome.instance(source) else { return false }
                return WindowMemory.Session(actual, source: source) == owner
            }.value
            guard !Task.isCancelled, self?.memory.generation == generation else { return }
            guard verified else {
                self?.stop(separate: true)
                return
            }
            let allowed = await Task.detached(priority: .utility) {
                ChromeEvents.hasWindowAccess(owner.pid)
            }.value
            guard !Task.isCancelled, self?.memory.generation == generation else { return }
            if !allowed {
                // App focus alone is enough for normal link delivery.
                self?.needsAccess = true
                self?.readFailure = .denied
                self?.onChange()
                return
            }
            let regular = app
            var lastSampleWasPrivate = false
            var earlySamples = 3
            while !Task.isCancelled {
                guard let self, self.memory.generation == generation, !regular.isTerminated else {
                    return
                }
                if regular.isActive && self.frontPID == owner.pid {
                    let known = self.memory.id
                    let firstReading = !self.memory.sampled
                    do {
                        let id = try await Task.detached(priority: .utility) {
                            try ChromeEvents(pid: owner.pid, exchange: ChromeEvents.automatic)
                                .frontRegularID(known: known)
                        }.value
                        guard !Task.isCancelled, self.memory.generation == generation else { return }
                        if regular.isActive && self.frontPID == owner.pid {
                            self.memory.observe(id, generation: generation)
                            let recovering = self.readFailure != nil
                            self.readFailure = nil
                            if firstReading || self.memory.id != known || recovering { self.onChange() }
                            lastSampleWasPrivate = id == nil
                        }
                    } catch Issue.denied {
                        guard !Task.isCancelled, self.memory.generation == generation else { return }
                        self.needsAccess = true
                        self.readFailure = .denied
                        self.onChange()
                        return
                    } catch {
                        guard !Task.isCancelled, self.memory.generation == generation else { return }
                        // A window can disappear mid-query. Never substitute a stale ID.
                        let issue = (error as? Issue) ?? .unavailable
                        if self.readFailure != issue {
                            self.readFailure = issue
                            self.onChange()
                        }
                        lastSampleWasPrivate = true
                    }
                }
                // Capture the very first focus change promptly, even if Chrome
                // has not finished bringing the clicked window forward yet.
                if earlySamples > 0 {
                    earlySamples -= 1
                    try? await Task.sleep(nanoseconds: 45_000_000)
                } else {
                    try? await Task.sleep(nanoseconds: lastSampleWasPrivate ? 400_000_000 : 200_000_000)
                }
            }
        }
    }
}
