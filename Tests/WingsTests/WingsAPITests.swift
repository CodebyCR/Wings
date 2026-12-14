import Foundation
import Testing
import Wings
import WingsAPI

struct Summary: Codable, Sendable, Equatable {
    var count: Int
}

// A shared API, as an app would declare it in its shared module.
@WingsAPI
protocol NotesAPI: Sendable {
    /// Returns a type with the method's name: the generated `SummaryCommand` must not shadow it.
    func summary() async throws -> Summary
    func add(_ text: String, pinned: Bool) async throws -> Int
    func list() async throws -> [String]
    func clear() async throws
    func fail(code: String) async throws -> Int
}

/// The host's implementation.
actor Notes: NotesAPI {
    private var items: [String] = []

    func add(_ text: String, pinned: Bool) -> Int {
        pinned ? items.insert(text, at: 0) : items.append(text)
        return items.count
    }

    func list() -> [String] { items }

    func summary() -> Summary { Summary(count: items.count) }

    func clear() { items.removeAll() }

    func fail(code: String) throws -> Int {
        throw CommandError(code: code, message: "Failed on purpose.")
    }
}

/// Calls commands like the bridge does: JSON in, JSON out, through the real CommandRegistry.
struct RegistryInvoker: WingsCommandInvoking {
    let registry: CommandRegistry

    func invoke<Command: WingsCommand & Encodable>(_ command: Command) async throws -> Command.Output
        where Command.Output: Decodable {
        let result = try await registry.invoke(Command.name, arguments: try JSONEncoder().encode(command))
        return try JSONDecoder().decode(Command.Output.self, from: result)
    }
}

@Suite("@WingsAPI end to end")
struct WingsAPITests {
    let registry = CommandRegistry()
    let api: NotesAPICommands.Client

    init() {
        NotesAPICommands.register(Notes(), on: registry)
        api = NotesAPICommands.Client(RegistryInvoker(registry: registry))
    }

    @Test func registersEveryMethodUnderItsName() {
        #expect(registry.commandNames == ["add", "clear", "fail", "list", "summary"])
        #expect(NotesAPICommands.AddCommand.name == "add")
    }

    @Test func clientCallsTheHostImplementation() async throws {
        #expect(try await api.add("b", pinned: false) == 1)
        #expect(try await api.add("a", pinned: true) == 2)
        #expect(try await api.list() == ["a", "b"])
        #expect(try await api.summary() == Summary(count: 2))
        try await api.clear()
        #expect(try await api.list() == [])
    }

    @Test func javaScriptSeesPlainCommandsAndFieldNames() async throws {
        // What `wings.invoke("add", { text: "x", pinned: false })` sends.
        let result = try await registry.invoke("add", arguments: Data(#"{"text":"x","pinned":false}"#.utf8))
        #expect(String(decoding: result, as: UTF8.self) == "1")
        let cleared = try await registry.invoke("clear", arguments: Data("{}".utf8))
        #expect(String(decoding: cleared, as: UTF8.self) == "null")
    }

    @Test func hostErrorsReachTheClientWithTheirCode() async {
        do {
            _ = try await api.fail(code: "nope")
            Issue.record("should throw")
        } catch let error as CommandError {
            #expect(error.code == "nope")
        } catch {
            Issue.record("unexpected \(error)")
        }
    }
}
