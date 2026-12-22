import CoreServices
import Foundation

typealias AE = NSAppleEventDescriptor
func four(_ string: String) -> UInt32 {
    precondition(string.utf8.count == 4)
    return string.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
}

// These are the standard events in Chrome's Resources/scripting.sdef.
// All events use a process address, never an application name or bundle ID.
struct ChromeEvents {
    let pid: pid_t
    let exchange: (AE) throws -> AE?

    static func interpret(_ reply: AE) throws -> AE? {
        let code = reply.paramDescriptor(forKeyword: four("errn"))?.int32Value ?? 0
        if code == -1743 || code == -1744 { throw Issue.denied }
        if code == -1728 { throw Issue.changed }
        guard code == 0 else { throw Issue.unavailable }
        return reply.paramDescriptor(forKeyword: four("----"))
    }

    // The operating system only presents access prompts in the user's
    // explicit Check Chrome Access action. This check is off the main thread.
    static func hasWindowAccess(_ pid: pid_t) -> Bool {
        let target = AE(processIdentifier: pid)
        return withExtendedLifetime(target) {
            AEDeterminePermissionToAutomateTarget(
                target.aeDesc, UInt32(typeWildCard),
                UInt32(typeWildCard), false) == noErr
        }
    }

    static func transmit(_ event: AE) throws -> AE? {
        try send(event, options: [.waitForReply, .canInteract, .dontRecord], timeout: 90)
    }

    static func automatic(_ event: AE) throws -> AE? {
        // Preserve the working standard URL handoff. Only the optional
        // scripting requests need non-interactive, short timeouts.
        if event.eventClass == four("GURL") { return try transmit(event) }
        let read = event.eventID == four("getd")
        return try send(
            event, options: [.waitForReply, .neverInteract, .dontRecord], timeout: read ? 1.0 : 10)
    }

    private static func send(_ event: AE, options: AE.SendOptions, timeout: TimeInterval) throws -> AE? {
        do {
            let reply = try event.sendEvent(options: options, timeout: timeout)
            return try interpret(reply)
        } catch let issue as Issue { throw issue } catch {
            let number = (error as NSError).code
            if number == -1743 || number == -1744 { throw Issue.denied }
            if number == -1728 { throw Issue.changed }
            throw Issue.unavailable
        }
    }

    private func record(_ type: String, _ fields: [String: AE]) throws -> AE {
        let record = AE.record()
        for (key, value) in fields { record.setDescriptor(value, forKeyword: four(key)) }
        guard let result = record.coerce(toDescriptorType: four(type)) else { throw Issue.unavailable }
        return result
    }

    private func object(_ kind: String, _ form: String, _ data: AE, _ parent: AE = .null()) throws -> AE {
        try record(
            "obj ",
            [
                "want": AE(typeCode: four(kind)), "form": AE(enumCode: four(form)),
                "seld": data, "from": parent,
            ])
    }

    private func all(_ kind: String, _ parent: AE = .null()) throws -> AE {
        var code = four("all ")
        guard let ordinal = AE(descriptorType: four("abso"), bytes: &code, length: 4) else {
            throw Issue.unavailable
        }
        return try object(kind, "indx", ordinal, parent)
    }

    private func window(_ id: String) throws -> AE {
        try object("cwin", "ID  ", AE(string: id))
    }

    private func property(_ key: String, of owner: AE) throws -> AE {
        try object("prop", "prop", AE(typeCode: four(key)), owner)
    }

    @discardableResult
    private func request(_ command: String, _ fields: [String: AE]) throws -> AE? {
        let event = AE(
            eventClass: four("core"), eventID: four(command),
            targetDescriptor: AE(processIdentifier: pid), returnID: -1, transactionID: 0)
        for (key, value) in fields { event.setParam(value, forKeyword: four(key)) }
        return try exchange(event)
    }

    private func get(_ key: String, on owner: AE) throws -> AE {
        guard let result = try request("getd", ["----": property(key, of: owner)]) else {
            throw Issue.unavailable
        }
        return result
    }

    private func set(_ key: String, on owner: AE, to value: AE) throws {
        try request("setd", ["----": property(key, of: owner), "data": value])
    }

    private func identifier(_ value: AE?) throws -> String {
        guard let id = value?.stringValue, !id.isEmpty,
            id.utf8.allSatisfy({ (48...57).contains($0) })
        else { throw Issue.changed }
        return id
    }

    private func mode(_ id: String) throws -> String {
        guard let mode = try get("mode", on: window(id)).stringValue else { throw Issue.changed }
        return mode
    }

    private func minimized(_ id: String) throws -> Bool {
        let flag = try get("pmnd", on: window(id))
        guard ["bool", "true", "fals", "long", "shor"].map(four).contains(flag.descriptorType)
        else { throw Issue.changed }
        return flag.booleanValue
    }

    // Poll only a single ID when Chrome is frontmost. Verify a new ID by
    // mode and minimized state. Never substitute a window behind Incognito.
    func frontRegularID(known: String?) throws -> String? {
        let front = try object("cwin", "indx", AE(int32: 1))
        let id = try identifier(get("ID  ", on: front))
        if id == known { return id }
        guard try mode(id) == "normal", try !minimized(id) else { return nil }
        return id
    }

    func windowIDs() throws -> [String] {
        let list = try get("ID  ", on: all("cwin"))
        guard list.descriptorType == four("list") else { throw Issue.unavailable }
        return try (0..<list.numberOfItems).map { try identifier(list.atIndex($0 + 1)) }
    }

    func destination(remembered: String? = nil) throws -> Policy.Window {
        try Policy.choose(windowIDs(), remembered: remembered, mode: mode, minimized: minimized)
    }

    // Try the remembered window first. Missing access, an interrupted sample,
    // a closed window, and ambiguous window order all use the same verified
    // Chrome application's standard URL handler. Never retry a possible send.
    enum Method: Equatable { case exactWindow, browser }
    @discardableResult
    func deliver(_ url: URL, remembered: String?, validate: () throws -> Void) throws -> Method {
        _ = try Policy.webLink(url)
        if let remembered, let destination = try? destination(remembered: remembered) {
            try validate()
            do {
                try open(url, in: destination)
                return .exactWindow
            } catch Issue.failedDelivery { throw Issue.failedDelivery } catch Issue.unsafeURL {
                throw Issue.unsafeURL
            } catch Issue.denied { /* Tab creation was explicitly refused. */  } catch Issue.changed
            { /* Window disappeared before the tab command. */  } catch Issue.unavailable
            { /* Event construction or restore failed before sending. */  }
        }
        try validate()
        try openInBrowser(url)
        return .browser
    }

    // Send a standard public URL open request directly to the chosen process.
    // Never ask the default handler (this app) to open the link recursively.
    func openInBrowser(_ url: URL) throws {
        let link = try Policy.webLink(url)
        let event = AE(
            eventClass: four("GURL"), eventID: four("GURL"),
            targetDescriptor: AE(processIdentifier: pid), returnID: -1, transactionID: 0)
        event.setParam(AE(string: link), forKeyword: four("----"))
        do { _ = try exchange(event) } catch Issue.denied { throw Issue.denied } catch {
            throw Issue.failedDelivery
        }
    }

    // Only the URL property of a freshly created tab gets the link.
    // The explicit stable window ID prevents a focus race between reads and writes.
    func open(_ url: URL, in selection: Policy.Window) throws {
        let link = try Policy.webLink(url)
        let target = try window(selection.id)
        if selection.minimized { try set("pmnd", on: target, to: AE(boolean: false)) }
        let insertion = try record(
            "insl", ["kobj": all("CrTb", target), "kpos": AE(enumCode: four("end "))])
        let properties = AE.record()
        properties.setDescriptor(AE(string: link), forKeyword: four("URL "))
        do {
            try request(
                "crel", ["kocl": AE(typeCode: four("CrTb")), "insh": insertion, "prdt": properties])
        } catch Issue.denied { throw Issue.denied } catch { throw Issue.failedDelivery }  // Never replay a possibly delivered request.
        if selection.needsFront { try? set("pidx", on: target, to: AE(int32: 1)) }
    }
}
