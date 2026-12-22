import Foundation

private var assertions = 0

func check(_ value: Bool, _ why: String) {
    assertions += 1
    if !value {
        print("FAIL: " + why)
        exit(1)
    }
}
func rejects(_ expected: Issue, _ block: () throws -> Void) {
    do {
        try block()
        check(false, "expected error")
    } catch { check((error as? Issue) == expected, "expected \(expected), got \(error)") }
}

// Capture a reference transaction with the system language component targeting this
// same headless executable. These calls have no target application outside this process.
final class Reference: NSObject {
    var captured: [AE] = []
    @objc func capture(_ event: AE, reply: AE) {
        // The manager owns the callback descriptor only for the duration of this call.
        let saved = AE(
            eventClass: event.eventClass, eventID: event.eventID,
            targetDescriptor: AE(processIdentifier: getpid()), returnID: -1, transactionID: 0)
        for key in ["----", "insh", "kocl", "prdt", "data"].map(four) {
            if let value = event.paramDescriptor(forKeyword: key) {
                saved.setParam(value, forKeyword: key)
            }
        }
        captured.append(saved)
    }
    func commands() -> [AE] {
        let manager = NSAppleEventManager.shared()
        let codes = ["crel", "getd", "setd"].map(four)
        for id in codes {
            manager.setEventHandler(
                self, andSelector: #selector(capture(_:reply:)), forEventClass: four("core"),
                andEventID: id)
        }
        defer {
            for id in codes { manager.removeEventHandler(forEventClass: four("core"), andEventID: id) }
        }
        let source = """
            tell current application
                get id of every window
                get «class mode» of window id "37"
                get «class pmnd» of window id "37"
                make new «class CrTb» at end of every «class CrTb» of window id "37" with properties {«class URL »:"https://example.invalid/"}
                set index of window id "37" to 1
            end tell
            """
        var err: NSDictionary?
        let script = NSAppleScript(source: source)!
        _ = script.executeAndReturnError(&err)
        check(err == nil && captured.count == 5, "isolated reference events")
        return captured
    }
}

func compare(_ actual: AE, _ expected: AE, _ context: String) {
    check(actual.descriptorType == expected.descriptorType, context + ": descriptor type")
    if actual.isRecordDescriptor {
        check(actual.numberOfItems == expected.numberOfItems, context + ": field count")
        for i in 0..<expected.numberOfItems {
            let key = expected.keywordForDescriptor(at: i + 1)
            guard let field = actual.forKeyword(key), let reference = expected.forKeyword(key)
            else {
                check(false, context + ": missing field")
                return
            }
            compare(field, reference, context + "." + String(key, radix: 16))
        }
    } else {
        check(actual.data == expected.data, context + ": bytes equal")
    }
}

func compareEvent(_ model: AE, _ actual: AE) {
    check(model.eventClass == actual.eventClass && model.eventID == actual.eventID, "event class and ID")
    for key in ["----", "insh", "kocl", "prdt", "data"] {
        let expect = model.paramDescriptor(forKeyword: four(key))
        let got = actual.paramDescriptor(forKeyword: four(key))
        check((expect == nil) == (got == nil), "parameter presence \(key)")
        if let expect, let got { compare(got, expect, key) }
    }
}

@main struct RunTests {
    static func main() throws {
        for (marker, pid) in [("demo-host-1982", pid_t(1982)), ("host-555", 555)] {
            check(Policy.owner(marker) == pid, "process marker")
        }
        for marker in [
            "", "-543", "host-0", "host-1", "/tmp/demo-99", "host-655555555555555", "host-pid",
            "host-4\n",
        ] {
            check(Policy.owner(marker) == nil, "reject malformed marker")
        }
        for name in ["openclaw", "work-1", "A_9", String(repeating: "a", count: 64)] {
            check(Policy.isProfileName(name), "valid managed profile name")
        }
        for name in [
            "", ".", "..", "../../test", "/absolute", "a/b", "a b", "a%2fb", "x.y", "-prefix", "_a", "α",
            "a\n", String(repeating: "b", count: 65),
        ] {
            check(!Policy.isProfileName(name), "reject ambiguous path components")
        }
        let url = URL(string: "https://example.invalid/")!
        for text in [
            "https://example.invalid/?p=a%20b&n=%22%26#x", "http://localhost:3000/page",
            "https://[::1]:8080/hello", "https://example.invalid/a/b?z=%2F%2F&zz=+%23%25",
            "https://example.invalid/?q=%22%0Ado%20shell%20script%22",
        ] {
            check(try Policy.webLink(URL(string: text)!) == text, "unchanged link")
        }
        for text in [
            "file:///etc/hosts", "data:text/plain,abc", "javascript:alert(1)", "ftp://example.invalid",
            "chrome://settings", "mailto:test@example.invalid", "https:example.invalid",
            "https://u:p@example.invalid/", "http:///path", "custom:foo",
        ] {
            rejects(.unsafeURL) { _ = try Policy.webLink(URL(string: text)!) }
        }
        let regular: (String) -> String = { _ in "normal" }
        let visible: (String) -> Bool = { _ in false }
        let owner = WindowMemory.Session(pid: 100, started: Date(timeIntervalSince1970: 42))
        var tracker = WindowMemory()
        tracker.activate(owner)
        let first = tracker.generation
        tracker.observe("9", generation: first)
        tracker.observe("23", generation: first)
        // The user selected 23. Chrome now reports the main profile 9 first.
        tracker.leave()
        tracker.observe("9", generation: first)
        let b = try Policy.choose(
            ["9", "23"],
            remembered: tracker.route(managedEnabled: true, liveManaged: nil, windowReadable: true)
                .windowFor(owner), mode: regular, minimized: visible)
        check(b.id == "23" && b.needsFront, "retain last focus despite inactive reorder")
        tracker.activate(owner)
        tracker.observe("9", generation: first)
        check(tracker.id == "23", "reject old reply after new activation")
        check(
            tracker.route(managedEnabled: true, liveManaged: nil, windowReadable: true).windowFor(owner)
                == nil, "never reuse a stale ID on a fast switch")
        check(
            tracker.route(managedEnabled: true, liveManaged: nil, windowReadable: true).source
                == .personal, "retain captured process while sampling")
        let unconfirmed = tracker.route(managedEnabled: true, liveManaged: nil, windowReadable: true)
            .windowFor(owner)
        check(
            try Policy.choose(["9"], remembered: unconfirmed, mode: regular, minimized: visible).id
                == "9", "one personal window after a fast switch")
        rejects(.needsVisit) {
            _ = try Policy.choose(
                ["9", "23"], remembered: unconfirmed, mode: regular, minimized: visible)
        }
        tracker.observe("9", generation: tracker.generation)
        tracker.observe(nil, generation: tracker.generation)
        tracker.leave()
        let a = try Policy.choose(
            ["9", "23"],
            remembered: tracker.route(managedEnabled: true, liveManaged: nil, windowReadable: true)
                .windowFor(owner), mode: regular, minimized: visible)
        check(a.id == "9" && !a.needsFront, "second activation follows new selection, ignores Incognito")
        rejects(.changed) {
            _ = try Policy.choose(["9"], remembered: "23", mode: regular, minimized: visible)
        }
        rejects(.changed) {
            _ = try Policy.choose(
                ["9", "23"], remembered: "23", mode: { _ in "incognito" }, minimized: visible)
        }
        rejects(.needsVisit) { _ = try Policy.choose(["9", "23"], mode: regular, minimized: visible) }
        tracker.leave(separateChrome: true)
        check(
            tracker.route(managedEnabled: true, liveManaged: nil, windowReadable: true)
                == .personalDefault, "unverified Chrome is excluded")
        tracker.activate(owner)
        let restarted = WindowMemory.Session(pid: 100, started: Date(timeIntervalSince1970: 90))
        check(
            tracker.route(managedEnabled: true, liveManaged: nil, windowReadable: true).windowFor(
                restarted) == nil, "ignore stale window after restart")
        tracker.activate(restarted)
        check(tracker.id == nil, "reset on restart")
        let m = try Policy.choose(["7", "8"], remembered: "8", mode: regular, minimized: { $0 == "7" })
        check(m.id == "8" && m.needsFront, "remembered visible window")
        let restore = try Policy.choose(
            ["7", "8"], remembered: "7", mode: regular, minimized: { _ in true })
        check(restore.id == "7" && restore.minimized, "restore only the requested window")
        rejects(.noWindow) { _ = try Policy.choose([], mode: regular, minimized: visible) }
        rejects(.noWindow) {
            _ = try Policy.choose(["2", "4"], mode: { _ in "incognito" }, minimized: visible)
        }
        rejects(.noWindow) {
            _ = try Policy.choose(["5"], mode: { _ in "unrecognized" }, minimized: visible)
        }

        let reference = Reference().commands()
        var received = [AE]()
        let pid = getpid()
        let chrome = ChromeEvents(
            pid: pid,
            exchange: { event in
                received.append(event)
                check(
                    event.attributeDescriptor(forKeyword: four("addr"))?.data
                        == AE(processIdentifier: pid).data, "PID target")
                if event.eventID != four("getd") { return nil }
                let key = event.paramDescriptor(forKeyword: four("----"))!.forKeyword(four("seld"))!
                    .typeCodeValue
                if key == four("ID  ") {
                    let list = AE.list()
                    list.insert(AE(string: "99"), at: 1)
                    list.insert(AE(string: "37"), at: 2)
                    return list
                }
                if key == four("mode") { return AE(string: "normal") }
                if key == four("pmnd") { return AE(boolean: false) }
                check(false, "unexpected property read")
                return nil
            })
        let selected = try chrome.destination(remembered: "37")
        check(
            selected.id == "37" && selected.needsFront, "keep background target with two normal profiles")
        try chrome.open(url, in: selected)
        check(received.count == 5, "event count")
        for (index, actual) in [0, 1, 2, 3, 4].enumerated() {
            compareEvent(reference[index], received[actual])
        }
        check(received.filter({ $0.eventID == four("crel") }).count == 1, "one tab")
        let trick = URL(string: "https://example.invalid/?a=%22&a=%0A%26b%3Dc#two+words")!
        try chrome.open(trick, in: a)
        check(
            received.last?.paramDescriptor(forKeyword: four("prdt"))?.forKeyword(four("URL "))?
                .stringValue == trick.absoluteString, "literal URL, including escaped delimiters")
        let before = received.count
        rejects(.unsafeURL) { try chrome.open(URL(string: "javascript:1")!, in: selected) }
        check(received.count == before, "invalid URLs produce no events")
        var count = 0
        let broken = ChromeEvents(
            pid: pid,
            exchange: { _ in
                count += 1
                throw Issue.unavailable
            })
        rejects(.failedDelivery) { try broken.open(url, in: selected) }
        check(count == 1, "no repeat after ambiguous error")
        for (number, issue) in [
            (-1743, Issue.denied), (-1744, .denied), (-1728, .changed), (-1712, .unavailable),
        ] {
            let reply = AE(
                eventClass: four("aevt"), eventID: four("ansr"),
                targetDescriptor: AE(processIdentifier: pid), returnID: -1, transactionID: 0)
            reply.setParam(AE(int32: Int32(number)), forKeyword: four("errn"))
            rejects(issue) { _ = try ChromeEvents.interpret(reply) }
        }
        var sampleNumber = 0
        var sampleMode = "normal"
        let sample = ChromeEvents(
            pid: pid,
            exchange: { e in
                sampleNumber += 1
                check(e.eventID == four("getd"), "focus tracking is read-only")
                let query = e.paramDescriptor(forKeyword: four("----"))!
                let key = query.forKeyword(four("seld"))!.typeCodeValue
                if key == four("ID  ") {
                    check(
                        query.forKeyword(four("from"))!.forKeyword(four("seld"))!.int32Value == 1,
                        "read only front ID")
                    return AE(string: "777")
                }
                if key == four("mode") { return AE(string: sampleMode) }
                if key == four("pmnd") { return AE(boolean: false) }
                check(false, "unexpected property during focus tracking")
                return nil
            })
        check(try sample.frontRegularID(known: nil) == "777", "sample active regular window")
        check(sampleNumber == 3, "new window validation")
        check(
            try sample.frontRegularID(known: "777") == "777" && sampleNumber == 4,
            "unchanged window costs one request")
        sampleMode = "incognito"
        check(
            try sample.frontRegularID(known: "23") == nil, "private window cannot replace remembered ID")
        var wrongWindowRequests = 0
        let closed = ChromeEvents(
            pid: pid,
            exchange: { e in
                wrongWindowRequests += 1
                let list = AE.list()
                list.insert(AE(string: "99"), at: 1)
                return list
            })
        rejects(.changed) { _ = try closed.destination(remembered: "37") }
        check(wrongWindowRequests == 1, "do not redirect a missing target")
        // Both browsers may use exactly the same numeric window ID.
        let managed = WindowMemory.Session(
            pid: 222, started: Date(timeIntervalSince1970: 65), source: .openClaw)
        var combined = WindowMemory()
        check(
            ChromeSource.match(pid: 100, visible: true, personal: 100, managed: 222, enabled: true)
                == .personal, "ordinary process")
        check(
            ChromeSource.match(pid: 222, visible: true, personal: 100, managed: 222, enabled: true)
                == .openClaw, "approved foreground copy")
        check(
            ChromeSource.match(pid: 222, visible: false, personal: 100, managed: 222, enabled: true)
                == nil, "approved PID cannot be headless")
        check(
            ChromeSource.match(pid: 223, visible: true, personal: 100, managed: 222, enabled: true)
                == nil, "other browser root is not eligible")
        check(
            ChromeSource.match(pid: 222, visible: true, personal: 100, managed: 222, enabled: false)
                == nil, "disable OpenClaw")
        check(
            ChromeSource.match(pid: 222, visible: true, personal: 222, managed: 222, enabled: true)
                == nil, "reject conflicting process ownership")
        func choose(_ enabled: Bool = true, _ accessible: Bool = true) -> AutomaticRoute {
            combined.route(managedEnabled: enabled, liveManaged: managed, windowReadable: accessible)
        }
        check(choose() == .personalDefault, "cold start defaults to personal even with managed running")
        check(choose(false) == .personalDefault, "personal-only mode on open")
        check(
            combined.route(managedEnabled: true, liveManaged: nil, windowReadable: false)
                == .personalDefault, "cold start, no permission")
        combined.activate(owner)
        combined.observe("37", generation: combined.generation)
        let oldGeneration = combined.generation
        combined.leave()
        let queued = choose()
        combined.activate(managed)
        combined.observe("99", generation: oldGeneration)
        check(choose().source == .openClaw, "the active process survives a missed first response")
        check(choose().window == nil, "late report from another process is not reused")
        check(queued.source == .personal && queued.window == "37", "queued URL keeps its original target")
        check(choose(true, false).source == .openClaw, "no Automation permission still follows process")
        check(choose(true, false).window == nil, "no window scripting without permission")
        check(
            combined.route(managedEnabled: true, liveManaged: nil, windowReadable: true)
                == .personalDefault, "missing managed browser never launched")
        combined.observe(nil, generation: combined.generation)
        check(choose() == .personalDefault, "private-only managed observation cannot opt in")
        combined.observe("37", generation: combined.generation)
        combined.leave()
        check(choose().source == .openClaw, "from personal to selected OpenClaw")
        check(choose().windowFor(managed) == "37", "deliver to exact approved window")
        check(choose().windowFor(owner) == nil, "do not mix up identical window IDs")
        check(choose(false) == .personalDefault, "managed routing can be switched off")
        check(
            choose(true, false).source == .openClaw && choose(true, false).window == nil,
            "target intact when exact access lost")
        let relaunched = WindowMemory.Session(
            pid: 222, started: Date(timeIntervalSince1970: 500), source: .openClaw)
        check(
            combined.route(managedEnabled: true, liveManaged: relaunched, windowReadable: true)
                == .personalDefault, "reject replacement process")
        rejects(.changed) { try choose().validate(relaunched, enabled: true) }
        rejects(.changed) { try choose().validate(managed, enabled: false) }
        rejects(.changed) { try choose().validate(owner, enabled: true) }
        try choose().validate(managed, enabled: true)
        try AutomaticRoute.personalDefault.validate(owner, enabled: false)
        rejects(.changed) { try AutomaticRoute.personalDefault.validate(managed, enabled: true) }
        var tabCount = 0
        let simulated = ChromeEvents(
            pid: managed.pid,
            exchange: { e in
                check(
                    e.attributeDescriptor(forKeyword: four("addr"))?.data
                        == AE(processIdentifier: managed.pid).data, "direct managed PID")
                if e.eventID == four("crel") {
                    tabCount += 1
                    let address = e.paramDescriptor(forKeyword: four("insh"))?.forKeyword(four("kobj"))?
                        .forKeyword(four("from"))
                    check(
                        address?.forKeyword(four("seld"))?.stringValue == "37",
                        "creation uses managed window ID")
                }
                return nil
            })
        try simulated.open(
            url,
            in: Policy.choose(
                ["99", "37"], remembered: choose().windowFor(managed), mode: regular, minimized: visible))
        check(tabCount == 1, "one managed tab only")
        combined.activate(owner)
        combined.observe("37", generation: combined.generation)
        combined.leave()
        check(choose().source == .personal, "switch back to personal window")
        check(choose().windowFor(managed) == nil, "managed process cannot inherit personal window")
        combined.invalidate()
        check(choose() == .personalDefault, "invalidate defaults to personal")
        combined.activate(managed)
        combined.observe("9", generation: combined.generation)
        combined.leave(separateChrome: true)
        check(choose() == .personalDefault, "unverified process does not trigger managed routing")
        var checked = 0
        received.removeAll()
        let precise = try chrome.deliver(trick, remembered: "37") { checked += 1 }
        check(precise == .exactWindow && checked == 1, "verified exact delivery")
        check(
            received.filter({ $0.eventID == four("crel") }).count == 1
                && !received.contains(where: { $0.eventID == four("GURL") }),
            "only the tab event delivers the URL")
        for failure in [Issue.denied, .unavailable, .changed, .noWindow, .needsVisit] {
            var commands = [UInt32]()
            let native = ChromeEvents(
                pid: managed.pid,
                exchange: { e in
                    check(
                        e.attributeDescriptor(forKeyword: four("addr"))?.data
                            == AE(processIdentifier: managed.pid).data,
                        "same approved PID during fallback")
                    commands.append(e.eventID)
                    if e.eventID == four("getd") { throw failure }
                    check(
                        e.paramDescriptor(forKeyword: four("----"))?.stringValue == trick.absoluteString,
                        "native fallback gets original URL")
                    return nil
                })
            let method = try native.deliver(trick, remembered: "37") {}
            check(
                method == .browser && commands == ["getd", "GURL"].map(four),
                "lookup failure opens directly once")
        }
        var sends = 0
        let unconfirmedSend = ChromeEvents(
            pid: pid,
            exchange: { e in
                if e.eventID == four("getd") { return try chrome.exchange(e) }
                sends += 1
                throw Issue.unavailable
            })
        rejects(.failedDelivery) { try unconfirmedSend.deliver(trick, remembered: "37") {} }
        check(sends == 1, "never send again on a tab creation timeout")
        sends = 0
        rejects(.changed) { try unconfirmedSend.deliver(trick, remembered: "37") { throw Issue.changed } }
        check(sends == 0, "identity change before delivery cancels all sends")
        rejects(.changed) { try unconfirmedSend.deliver(trick, remembered: nil) { throw Issue.changed } }
        check(sends == 0, "native fallback requires live identity")
        rejects(.unsafeURL) {
            try unconfirmedSend.deliver(URL(string: "data:text/plain,x")!, remembered: nil) {}
        }
        check(sends == 0, "unsafe URL rejected in the automatic path")
        // Alternate two process identities and force every window read to be
        // unavailable. Every click must reach the right browser exactly once.
        for n in 0..<24 {
            let expected = n % 2 == 0 ? managed : owner
            combined.activate(expected)
            if n % 3 == 0 { combined.observe("37", generation: combined.generation) }
            combined.leave()
            let chosen = choose(true, false)
            check(
                chosen.owner == expected && chosen.window == nil, "automatic switch without window access"
            )
            var opens = 0
            let target = ChromeEvents(
                pid: chosen.owner!.pid,
                exchange: { e in
                    check(
                        e.eventID == four("GURL"), "no scripting command when window access unavailable")
                    check(
                        e.attributeDescriptor(forKeyword: four("addr"))?.data
                            == AE(processIdentifier: expected.pid).data, "right selected browser")
                    opens += 1
                    return nil
                })
            try target.deliver(trick, remembered: chosen.window) {
                try chosen.validate(expected, enabled: true)
            }
            check(opens == 1, "one native open per click")
        }
        var requests = 0
        let browser = ChromeEvents(
            pid: pid,
            exchange: { e in
                requests += 1
                check(
                    e.eventClass == four("GURL") && e.eventID == four("GURL"), "standard macOS URL event")
                check(
                    e.attributeDescriptor(forKeyword: four("addr"))?.data
                        == AE(processIdentifier: pid).data, "automatic link delivered to selected PID")
                check(
                    e.paramDescriptor(forKeyword: four("----"))?.stringValue == trick.absoluteString,
                    "pending URL preserved exactly")
                return nil
            })
        try browser.openInBrowser(trick)
        rejects(.unsafeURL) { try browser.openInBrowser(URL(string: "file:///etc/hosts")!) }
        check(requests == 1, "one URL command, no recursion")
        count = 0
        rejects(.failedDelivery) { try broken.openInBrowser(trick) }
        check(count == 1, "uncertain GURL is not resent")
        print("PASS \(assertions) assertions, including native event parity. No browser contacted.")
    }
}
