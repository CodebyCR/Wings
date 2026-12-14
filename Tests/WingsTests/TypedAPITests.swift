import Foundation
import Testing
@testable import Wings

/// The typed host API on top of WingsShared: commands and events are types shared with the frontend.
@Suite("Typed commands and events")
struct TypedAPITests {
    struct Add: WingsCommand, Codable {
        typealias Output = Int
        static let name = "add"
        var a: Int
        var b: Int
    }

    struct Clear: WingsCommand, Codable {
        typealias Output = NoOutput
        static let name = "clear"
    }

    struct Saved: WingsEvent, Codable, Equatable {
        static let name = "files/saved"
        var path: String
    }

    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Saved] = []
        func append(_ value: Saved) { lock.withLock { values.append(value) } }
        var all: [Saved] { lock.withLock { values } }
    }

    @Test func registersUnderTheCommandName() async throws {
        let registry = CommandRegistry()
        registry.register(Add.self) { add in add.a + add.b }
        let result = try await registry.invoke("add", arguments: Data(#"{"a":2,"b":3}"#.utf8))
        #expect(String(decoding: result, as: UTF8.self) == "5")
        #expect(registry.commandNames == ["add"])
    }

    @Test func noOutputIsNull() async throws {
        let registry = CommandRegistry()
        registry.register(Clear.self) { _ in NoOutput() }
        let result = try await registry.invoke("clear", arguments: Data("{}".utf8))
        #expect(String(decoding: result, as: UTF8.self) == "null")
    }

    @Test func listensUnderTheEventName() async throws {
        let hub = EventHub()
        let box = Box()
        hub.listen(Saved.self) { saved in box.append(saved) }
        try await hub.deliver("files/saved", payloadJSON: #"{"path":"/tmp/a"}"#)
        #expect(box.all == [Saved(path: "/tmp/a")])
    }

    @Test func wrongArgumentsKeepTheirCode() async {
        let registry = CommandRegistry()
        registry.register(Add.self) { add in add.a + add.b }
        do {
            _ = try await registry.invoke("add", arguments: Data(#"{"a":"x"}"#.utf8))
            Issue.record("should fail")
        } catch {
            #expect(error.code == "invalid_arguments")
        }
    }
}
