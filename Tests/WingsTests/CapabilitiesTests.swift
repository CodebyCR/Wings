import Foundation
import Testing
@testable import Wings

/// Per-window allowlists: every way from the page into Swift is checked.
@Suite("Capabilities")
struct CapabilitiesTests {
    let registry = CommandRegistry()
    let events = EventHub()

    init() {
        for name in ["read", "write"] {
            registry.register(name) { name }
            registry.registerStream(name) { AsyncStream<Int> { $0.yield(1); $0.finish() } }
            registry.registerBinary(name) { (body: BinaryPayload) in body }
        }
    }

    func dispatcher(_ capabilities: Capabilities) -> Dispatcher {
        Dispatcher(registry: registry, events: events, allowedOrigins: [WingsApp.appOrigin], invokeKey: "k", capabilities: capabilities)
    }

    func refusal(_ kind: InvokeRequest.Kind, _ name: String, _ capabilities: Capabilities, key: String = "k") -> String? {
        dispatcher(capabilities).check(InvokeRequest(
            kind, command: name, origin: URL(string: "wings://app"), isMainFrame: true, invokeKey: key
        ))?.code
    }

    func binary(_ name: String, _ capabilities: Capabilities, key: String = "k") async -> IPCResponse {
        await BinaryIPC.respond(to: IPCRequest(
            method: "POST", url: URL(string: "wings://ipc/\(name)")!, headers: ["Origin": "wings://app", "X-Wings-Key": key]
        ), dispatcher: dispatcher(capabilities))
    }

    @Test func limitsCommandsStreamsAndBinaryCommands() async {
        let readOnly = Capabilities(commands: ["read"])
        for kind in [InvokeRequest.Kind.invoke, .streamOpen] {
            #expect(refusal(kind, "read", readOnly) == nil)
            #expect(refusal(kind, "write", readOnly) == "forbidden_command")
        }
        #expect(await binary("read", readOnly).status == 200)
        let refused = await binary("write", readOnly)
        #expect(refused.status == 403 && refused.headers["X-Wings-Error"] == "forbidden_command")
        #expect(refusal(.emit, "saved", readOnly) == nil) // events have their own list
    }

    @Test func limitsEvents() {
        let capabilities = Capabilities(events: ["saved"])
        #expect(refusal(.emit, "saved", capabilities) == nil)
        #expect(refusal(.emit, "other", capabilities) == "forbidden_event")
        #expect(refusal(.invoke, "write", capabilities) == nil)
    }

    @Test func allAndNone() async {
        #expect(refusal(.invoke, "write", .all) == nil && refusal(.emit, "x", .all) == nil)
        #expect(refusal(.invoke, "read", .none) == "forbidden_command" && refusal(.emit, "x", .none) == "forbidden_event")
        #expect(refusal(.streamNext(1), "", .none) == nil) // ids belong to the window's own streams
    }

    @Test func doesNotTellWhichCommandsExist() async {
        #expect(refusal(.invoke, "noSuchCommand", .none) == "forbidden_command")
        #expect(await binary("noSuchCommand", .none).status == 403)
        // The key is checked first.
        #expect(refusal(.invoke, "write", .none, key: "wrong") == "invalid_invoke_key")
        #expect(await binary("write", .none, key: "wrong").headers["X-Wings-Error"] == "invalid_invoke_key")
    }
}
