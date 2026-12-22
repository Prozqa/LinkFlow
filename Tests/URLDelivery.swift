import Foundation

// Confirm public URL events reach a named process and preserve the original
// text. The receiver is this test executable. No GUI or browser is started.
private final class Sink: NSObject {
    private(set) var deliveries = 0
    private(set) var value: String?
    @objc func capture(_ event: AE, reply: AE) {
        deliveries += 1
        value = event.paramDescriptor(forKeyword: four("----"))?.stringValue
    }
}

@main struct SelfDelivery {
    static func main() throws {
        let ownPID = getpid()
        let sink = Sink()
        let code = four("GURL")
        let manager = NSAppleEventManager.shared()
        manager.setEventHandler(
            sink, andSelector: #selector(Sink.capture(_:reply:)), forEventClass: code, andEventID: code)
        defer { manager.removeEventHandler(forEventClass: code, andEventID: code) }
        let synthetic = URL(string: "https://example.invalid/path?word=%22%26a%3Dc#z")!
        let sender = ChromeEvents(
            pid: ownPID,
            exchange: { event in
                precondition(
                    event.attributeDescriptor(forKeyword: four("addr"))?.data
                        == AE(processIdentifier: ownPID).data)
                return try ChromeEvents.automatic(event)
            })
        let method = try sender.deliver(synthetic, remembered: nil) {
            precondition(sender.pid == getpid())
        }
        precondition(method == .browser)
        guard sink.deliveries == 1, sink.value == synthetic.absoluteString else {
            print("FAIL: local URL event receipt")
            exit(1)
        }
        print("PASS: one standard URL event received by this test process with the original URL intact.")
    }
}
