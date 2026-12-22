import AppKit
import LightweightCodeRequirements
import Security

enum RegularChrome {
    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let apps = [
        URL(fileURLWithPath: "/Applications", isDirectory: true),
        home.appendingPathComponent("Applications", isDirectory: true),
    ]
    .map { $0.appendingPathComponent("Google Chrome.app", isDirectory: true) }
    private static let lock = home.appendingPathComponent(
        "Library/Application Support/Google/Chrome/SingletonLock")

    // Only read the process markers. Do not enumerate browser profiles.
    private static func marker(_ source: ChromeSource) -> pid_t? {
        let path: URL
        switch source {
        case .personal:
            path = lock
        case .openClaw:
            guard let profile = ManagedPreference.profile else { return nil }
            let directory = home.appendingPathComponent(".openclaw/browser", isDirectory: true)
                .appendingPathComponent(profile, isDirectory: true).appendingPathComponent(
                    "user-data", isDirectory: true)
            guard
                directory.resolvingSymlinksInPath().standardizedFileURL.path
                    == directory.standardizedFileURL.path
            else { return nil }
            path = directory.appendingPathComponent("SingletonLock")
        }
        guard let link = try? FileManager.default.destinationOfSymbolicLink(atPath: path.path) else {
            return nil
        }
        return Policy.owner(link)
    }

    static func instance(_ source: ChromeSource = .personal) -> NSRunningApplication? {
        guard let pid = marker(source), let app = NSRunningApplication(processIdentifier: pid),
            app.bundleIdentifier == "com.google.Chrome", app.activationPolicy == .regular,
            apps.contains(where: {
                app.executableURL?.standardizedFileURL
                    == $0.appendingPathComponent("Contents/MacOS/Google Chrome").standardizedFileURL
            }),
            !app.isTerminated, verifyProcess(pid)
        else { return nil }
        return app
    }

    static func activeSource(for app: NSRunningApplication, enabled: Bool) -> ChromeSource? {
        ChromeSource.match(
            pid: app.processIdentifier, visible: app.activationPolicy == .regular,
            personal: marker(.personal), managed: enabled ? marker(.openClaw) : nil, enabled: enabled)
    }

    private static func signedInstallation(_ bundle: URL) -> Bool {
        let condition =
            #"anchor apple generic and identifier "com.google.Chrome" and certificate leaf[subject.OU] = "EQHXZ8M8AV""#
        var code: SecStaticCode?
        var rule: SecRequirement?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code,
            SecRequirementCreateWithString(condition as CFString, [], &rule) == errSecSuccess, let rule
        else { return false }
        return SecStaticCodeCheckValidity(code, [.noNetworkAccess], rule) == errSecSuccess
    }

    @MainActor static func obtain() async throws -> NSRunningApplication {
        if let app = instance() { return app }
        let installed = await Task.detached { apps.first(where: signedInstallation) }.value
        guard let path = installed else { throw Issue.unknownChrome }
        // Never allow Launch Services to forward a link to a different Chrome.
        // On cold start, request a normal launch with no URL, then verify the owner again.
        if let link = try? FileManager.default.destinationOfSymbolicLink(atPath: lock.path),
            let pid = Policy.owner(link), NSRunningApplication(processIdentifier: pid) != nil
        {
            throw Issue.unknownChrome
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.allowsRunningApplicationSubstitution = false
        config.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: path, configuration: config)
        for _ in 0..<40 {
            try await Task.sleep(nanoseconds: 200_000_000)
            if let app = instance(), app.isFinishedLaunching { return app }
        }
        throw Issue.unknownChrome
    }
}

// Running Chrome may outlive its original executable after an in-place update.
private func verifyProcess(_ pid: pid_t) -> Bool {
    // Only the kernel audit identity of a running app is requested.
    var name: mach_port_name_t = 0
    guard task_name_for_pid(mach_task_self_, pid, &name) == KERN_SUCCESS else { return false }
    defer { mach_port_deallocate(mach_task_self_, name) }
    var token = audit_token_t()
    let words = MemoryLayout<audit_token_t>.size / MemoryLayout<integer_t>.size
    var count = mach_msg_type_number_t(words)
    let result = withUnsafeMutablePointer(to: &token) {
        $0.withMemoryRebound(to: integer_t.self, capacity: words) {
            task_info(name, task_flavor_t(TASK_AUDIT_TOKEN), $0, &count)
        }
    }
    guard result == KERN_SUCCESS, count == words,
        let task = SecTaskCreateWithAuditToken(nil, token)
    else { return false }
    do {
        let expected = try ProcessCodeRequirement.allOf {
            SigningIdentifier("com.google.Chrome")
            TeamIdentifier("EQHXZ8M8AV")
            ValidationCategory(.developerID)
        }
        return try SecTaskValidateForRequirement(task: task, requirement: expected)
    } catch { return false }
}
