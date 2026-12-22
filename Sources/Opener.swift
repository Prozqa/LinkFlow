import AppKit
import ServiceManagement

enum Defaults {
    static func usesOpener(_ scheme: String) -> Bool {
        guard let example = URL(string: scheme + "://example.invalid/") else { return false }
        let choice = NSWorkspace.shared.urlForApplication(toOpen: example)
        return choice?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
    }

    static var ready: Bool { usesOpener("http") && usesOpener("https") }

    @MainActor static func ask() async throws {
        for scheme in ["http", "https"] where !usesOpener(scheme) {
            try await NSWorkspace.shared.setDefaultApplication(
                at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme)
        }
    }
}

@main
@MainActor
final class Opener: NSObject, NSApplicationDelegate {
    // All non-UI checks return before NSApplication is initialized.
    static func main() {
        let command = CommandLine.arguments.dropFirst().first
        if command == "--check" {
            print(
                "LinkFlow \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")"
            )
            print("Architecture and app metadata loaded. No browser or user settings queried.")
            return
        }
        let delegate = Opener()
        let app = NSApplication.shared
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private struct Request {
        let url: URL
        let selection: WindowMemory
        let windowReadable: Bool
    }
    private var queue: [Request] = []
    private var pendingSetup = false
    private var receivedLinks = false
    private var busy = false
    private let tracker = FocusTracker()
    private var item: NSStatusItem!
    private let targetLabel = NSMenuItem()
    private let defaultsItem = NSMenuItem(
        title: "Set as Default Browser…", action: #selector(setDefault), keyEquivalent: "")
    private let managedItem = NSMenuItem(
        title: "Follow Visible OpenClaw", action: #selector(toggleManaged), keyEquivalent: "")
    private let loginItem = NSMenuItem(
        title: "Start at Login", action: #selector(toggleLogin), keyEquivalent: "")
    private let setupFlag = "completedSetup"
    private var configured: Bool { UserDefaults.standard.bool(forKey: setupFlag) }

    private func createMenu() {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.addItem(targetLabel)
        menu.addItem(.separator())
        defaultsItem.target = self
        menu.addItem(defaultsItem)
        let preferences = NSMenuItem(
            title: "Check Chrome Access…", action: #selector(checkAccess), keyEquivalent: "")
        preferences.target = self
        menu.addItem(preferences)
        managedItem.target = self
        managedItem.toolTip =
            "When you select the approved OpenClaw window, links can be visible to its agents."
        menu.addItem(managedItem)
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: "Quit LinkFlow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
        item.menu = menu
        refreshLogin()
        tracker.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    private func refresh() {
        guard item != nil else { return }
        let state = tracker.memory
        let text: String
        var symbol = "link"
        let source = state.route(
            managedEnabled: ManagedPreference.enabled,
            liveManaged: state.session, windowReadable: tracker.readFailure == nil)
        let browser = source.source.rawValue
        if let id = source.window {
            text = "\(browser) · Window #\(id)"
            symbol = "link.circle.fill"
        } else {
            text = "\(browser) · Automatic"
            if source.source == .openClaw { symbol = "link.circle.fill" }
        }
        targetLabel.title = text
        item.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "LinkFlow")
        item.button?.toolTip = "LinkFlow · " + text
        defaultsItem.isHidden = Defaults.ready
        managedItem.state = ManagedPreference.enabled ? .on : .off
    }

    private func refreshLogin() {
        Task {
            let enabled = await Task.detached { SMAppService.mainApp.status == .enabled }.value
            loginItem.state = enabled ? .on : .off
        }
    }

    @objc private func toggleManaged() {
        if ManagedPreference.enabled {
            ManagedPreference.select(nil)
        } else {
            let alert = NSAlert()
            alert.messageText = "Follow a visible OpenClaw browser?"
            alert.informativeText =
                "An agent could read private pages and sign-in links opened there. Focus can change automatically. Only enable this for a browser you trust.\n\nOpenClaw profile name"
            let field = NSTextField(string: "openclaw")
            field.frame = NSRect(x: 0, y: 0, width: 300, height: 24)
            field.placeholderString = "openclaw"
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            alert.addButton(withTitle: "Enable")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            let profile = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Policy.isProfileName(profile) else {
                dialog(
                    "Check the profile name",
                    "Use up to 64 letters, numbers, hyphens or underscores. Start with a letter or number."
                )
                return
            }
            ManagedPreference.select(profile)
        }
        tracker.preferenceChanged()
    }

    @objc private func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        } catch {
            dialog(
                "Check Login Items",
                "Open System Settings → General → Login Items & Extensions and check LinkFlow.")
        }
        refreshLogin()
    }

    @objc private func checkAccess() {
        guard !busy else { return }
        pendingSetup = true
        drain()
    }

    @objc private func setDefault() {
        guard !busy else { return }
        busy = true
        Task {
            await offerDefault()
            busy = false
            drain()
        }
    }

    private func offerDefault() async {
        UserDefaults.standard.set(true, forKey: setupFlag)
        guard !Defaults.ready else { return }
        let answer = dialog(
            "Open web links with LinkFlow?",
            "LinkFlow sends links to the Chrome window you last used. Links use personal Chrome until you select a window. Window access, OpenClaw and login startup are optional. Manage them from the link icon in the menu bar.",
            ["Set as Default…", "Later"])
        guard answer == 0 else { return }
        do { try await Defaults.ask() } catch { showDefaultInstructions() }
        refresh()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        createMenu()
        tracker.start()
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if !configured && !Defaults.ready && !receivedLinks && !busy { setDefault() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !Defaults.ready { setDefault() } else { refresh() }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        receivedLinks = true
        let (snapshot, readable) = tracker.snapshotForLink()
        queue.append(
            contentsOf: urls.map {
                Request(url: $0, selection: snapshot, windowReadable: readable)
            })
        drain()
    }

    private func drain() {
        guard !busy else { return }
        busy = true
        Task {
            while pendingSetup || !queue.isEmpty {
                if pendingSetup {
                    pendingSetup = false
                    await setup()
                } else {
                    let next = queue.removeFirst()
                    do { try await deliver(next) } catch { message(for: error) }
                }
            }
            busy = false
        }
    }

    // Exact targeting is optional. Only this menu action requests Automation.
    private func setup() async {
        let selected = tracker.memory.session?.source ?? .personal
        guard
            dialog(
                "Use exact Chrome windows?",
                "Allow LinkFlow to check window numbers and modes, then open a tab in the selected window. Without access, Chrome picks the window in the active browser.",
                ["Check Access", "Cancel"]) == 0
        else { return }
        do {
            try await Task.detached {
                guard let app = RegularChrome.instance(selected) else { throw Issue.unknownChrome }
                _ = try ChromeEvents(pid: app.processIdentifier, exchange: ChromeEvents.transmit)
                    .windowIDs()
            }.value
        } catch {
            message(for: error)
            return
        }
        tracker.start()
        dialog(
            "Window access is ready",
            "Select your Chrome window. The link menu will show its window number.")
    }

    private func showDefaultInstructions() {
        dialog(
            "Choose the default browser",
            "Go to System Settings → Desktop & Dock → Default web browser and select LinkFlow.")
    }

    private func deliver(_ request: Request) async throws {
        _ = try Policy.webLink(request.url)
        let enabled = ManagedPreference.enabled
        let managed = await Task.detached {
            enabled && request.selection.session?.source == .openClaw
                ? RegularChrome.instance(.openClaw) : nil
        }.value
        let route = request.selection.route(
            managedEnabled: enabled,
            liveManaged: managed.map { WindowMemory.Session($0, source: .openClaw) },
            windowReadable: request.windowReadable)
        let app: NSRunningApplication
        switch route.source {
        case .openClaw:
            guard let managed else { throw Issue.changed }
            app = managed
        case .personal:
            if let personal = await Task.detached(operation: { RegularChrome.instance() }).value {
                app = personal
            } else {
                app = try await RegularChrome.obtain()
            }
        }
        let owner = WindowMemory.Session(app, source: route.source)
        try route.validate(owner, enabled: ManagedPreference.enabled)
        let link = request.url
        try await Task.detached {
            let events = ChromeEvents(pid: owner.pid, exchange: ChromeEvents.automatic)
            _ = try events.deliver(link, remembered: route.windowFor(owner)) {
                let currentSetting = ManagedPreference.enabled
                guard let actual = RegularChrome.instance(route.source),
                    WindowMemory.Session(actual, source: route.source) == owner,
                    RegularChrome.activeSource(for: actual, enabled: currentSetting) == route.source
                else { throw Issue.changed }
                try route.validate(owner, enabled: currentSetting)
            }
        }.value
        guard !app.isTerminated else { return }
        NSApp.yieldActivation(to: app)
        app.activate(options: [])
    }

    @discardableResult private func dialog(
        _ title: String, _ detail: String, _ buttons: [String] = ["OK"]
    ) -> Int {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = detail
        for button in buttons { alert.addButton(withTitle: button) }
        NSApp.activate()
        return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }

    private func message(for error: Error) {
        switch (error as? Issue) ?? .unavailable {
        case .denied:
            dialog(
                "Allow access to Google Chrome",
                "Open System Settings → Privacy & Security → Automation. Expand LinkFlow and turn on Google Chrome, then try again."
            )
        case .unsafeURL:
            dialog(
                "This link wasn’t opened",
                "LinkFlow accepts only HTTP and HTTPS links without embedded login details.")
        case .otherChrome, .needsVisit, .noWindow, .changed:
            dialog(
                "Chrome changed during delivery",
                "The browser changed or closed. The link wasn’t sent. Please open it again.")
        case .unknownChrome:
            dialog(
                "Open Google Chrome first",
                "Open a regular window in Google Chrome from Applications, then try again. No link was sent to another browser instance."
            )
        case .failedDelivery:
            dialog(
                "Check your Chrome window",
                "Chrome didn’t confirm the new tab. To avoid a duplicate, the link wasn’t sent again.")
        case .unavailable:
            dialog(
                "Couldn’t reach Google Chrome",
                "Check that a regular Chrome window is open and that Google Chrome is enabled under System Settings → Privacy & Security → Automation → LinkFlow. Then try again."
            )
        }
    }
}
