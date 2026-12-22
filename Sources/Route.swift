import Foundation

enum Issue: Error, Equatable {
    case unsafeURL, unknownChrome, noWindow, unavailable, denied, failedDelivery, changed, needsVisit,
        otherChrome
}

enum ChromeSource: String {
    case personal = "Chrome"
    case openClaw = "OpenClaw"

    // Match only the two approved data directories. A common bundle ID is insufficient.
    static func match(pid: pid_t, visible: Bool, personal: pid_t?, managed: pid_t?, enabled: Bool)
        -> ChromeSource?
    {
        guard visible, pid > 1, personal != managed else { return nil }
        if pid == personal { return .personal }
        if enabled && pid == managed { return .openClaw }
        return nil
    }
}

enum Policy {
    // A profile is a single directory name under OpenClaw's browser folder.
    static func isProfileName(_ value: String) -> Bool {
        let bytes = value.utf8
        func basic(_ ch: UInt8) -> Bool {
            (48...57).contains(ch) || (65...90).contains(ch) || (97...122).contains(ch)
        }
        guard let first = bytes.first, bytes.count <= 64, basic(first) else { return false }
        return bytes.allSatisfy { basic($0) || $0 == 45 || $0 == 95 }
    }

    static func webLink(_ url: URL) throws -> String {
        let raw = url.absoluteString
        guard url.baseURL == nil,
            let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            raw.lowercased().hasPrefix(scheme + "://"), url.host?.isEmpty == false,
            url.user == nil, url.password == nil, !raw.contains("\\"),
            !raw.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { throw Issue.unsafeURL }
        return raw
    }

    static func owner(_ link: String) -> pid_t? {
        guard !link.contains("/"), let dash = link.lastIndex(of: "-"), dash > link.startIndex else {
            return nil
        }
        let digits = link[link.index(after: dash)...]
        guard digits.utf8.allSatisfy({ (48...57).contains($0) }), let id = pid_t(digits), id > 1 else {
            return nil
        }
        return id
    }

    struct Window: Equatable {
        let id: String
        let minimized: Bool
        let needsFront: Bool
    }

    // Incoming links must never be routed by inactive Chrome window order.
    static func choose(
        _ ids: [String], remembered: String? = nil, mode: (String) throws -> String,
        minimized: (String) throws -> Bool
    ) throws -> Window {
        let target: String
        if let remembered {
            guard ids.contains(remembered), try mode(remembered) == "normal" else { throw Issue.changed }
            target = remembered
        } else {
            var only: String?
            for id in ids where try mode(id) == "normal" {
                guard only == nil else { throw Issue.needsVisit }
                only = id
            }
            guard let only else { throw Issue.noWindow }
            target = only
        }
        let hidden = try minimized(target)
        return Window(id: target, minimized: hidden, needsFront: hidden || target != ids.first)
    }
}

// One ephemeral window identifier tied to a specific Chrome process lifetime.
// Generations invalidate replies that arrive after a switch or reactivation.
struct WindowMemory {
    struct Session: Equatable {
        let pid: pid_t
        let started: Date?
        let source: ChromeSource
        init(pid: pid_t, started: Date?, source: ChromeSource = .personal) {
            self.pid = pid
            self.started = started
            self.source = source
        }
    }
    private(set) var session: Session?
    private(set) var id: String?
    private(set) var generation: UInt64 = 0
    private(set) var active = false
    private(set) var separate = false
    private(set) var sampled = false
    private(set) var lost = false

    mutating func invalidate() {
        leave()
        session = nil
        id = nil
        sampled = false
        separate = false
        lost = true
    }

    mutating func activate(_ owner: Session) {
        generation &+= 1
        if session != owner { id = nil }
        lost = false
        session = owner
        active = true
        sampled = false
        separate = false
    }

    mutating func leave(separateChrome: Bool = false) {
        generation &+= 1
        active = false
        if separateChrome { separate = true }
    }

    mutating func observe(_ front: String?, generation stamp: UInt64) {
        guard active, stamp == generation else { return }
        sampled = true
        if let front { id = front }
    }

    // App activation and exact-window discovery are independent. If the
    // window query hasn't finished, keep the browser that was actually used.
    func route(managedEnabled: Bool, liveManaged: Session?, windowReadable: Bool) -> AutomaticRoute {
        guard !separate, !lost, let session, session.started != nil else { return .personalDefault }
        if session.source == .openClaw {
            guard managedEnabled, session == liveManaged else { return .personalDefault }
            // A private-only observation must never opt a new managed browser in.
            if sampled && id == nil { return .personalDefault }
        }
        let window = sampled && windowReadable ? id : nil
        return AutomaticRoute(source: session.source, owner: session, window: window)
    }
}

struct AutomaticRoute: Equatable {
    let source: ChromeSource
    let owner: WindowMemory.Session?
    let window: String?
    static let personalDefault = AutomaticRoute(source: .personal, owner: nil, window: nil)

    // The managed instance must match the observed process lifetime, even
    // for the process-only URL event. A replacement gets no inherited link.
    func validate(_ live: WindowMemory.Session, enabled: Bool) throws {
        guard live.started != nil && live.source == source else { throw Issue.changed }
        if source == .openClaw && (!enabled || owner != live) { throw Issue.changed }
    }

    func windowFor(_ live: WindowMemory.Session) -> String? {
        live == owner ? window : nil
    }
}
