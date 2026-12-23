import Foundation
import Testing
@testable import Wings

@Suite("Commands")
struct CommandTests {
    struct Sum: Codable, Sendable { var a: Int; var b: Int }
    struct Boom: Error {}

    @Test func invokesTypedCommands() async throws {
        let registry = CommandRegistry()
        registry.register("sum") { (args: Sum) in args.a + args.b }
        registry.register("ping") { "pong" }

        let sum = try await registry.invoke("sum", arguments: Data(#"{"a":2,"b":3}"#.utf8))
        #expect(String(decoding: sum, as: UTF8.self) == "5")
        let ping = try await registry.invoke("ping", arguments: Data())
        #expect(String(decoding: ping, as: UTF8.self) == #""pong""#)
        #expect(registry.commandNames == ["ping", "sum"])
    }

    @Test func reportsErrorsWithCodes() async {
        let registry = CommandRegistry()
        registry.register("sum") { (args: Sum) in args.a + args.b }
        registry.register("fail") { () async throws -> Int in throw Boom() }
        registry.register("custom") { () async throws -> Int in
            throw CommandError(code: "not_allowed", message: "Nope")
        }

        await #expect(throws: CommandError.unknownCommand("missing")) {
            try await registry.invoke("missing", arguments: Data())
        }
        for (name, code) in [("sum", "invalid_arguments"), ("fail", "command_failed"), ("custom", "not_allowed")] {
            do {
                _ = try await registry.invoke(name, arguments: Data(#"{"a":"x"}"#.utf8))
                Issue.record("\(name) should fail")
            } catch {
                #expect(error.code == code)
            }
        }
    }

    @Test func buildsBridgeReplies() async throws {
        let registry = CommandRegistry()
        registry.register("ping") { "pong" }

        let ok = await BridgeMessage.reply(command: "ping", argumentsJSON: "{}", registry: registry)
        let okObject = try #require(JSONSerialization.jsonObject(with: Data(ok.utf8)) as? [String: Any])
        #expect(okObject["ok"] as? Bool == true)
        #expect(okObject["value"] as? String == "pong")

        let failed = await BridgeMessage.reply(command: "nope", argumentsJSON: "{}", registry: registry)
        let failedObject = try #require(JSONSerialization.jsonObject(with: Data(failed.utf8)) as? [String: Any])
        #expect(failedObject["ok"] as? Bool == false)
        #expect((failedObject["error"] as? [String: Any])?["code"] as? String == "unknown_command")
    }

    @Test func eventScriptEscapesNames() throws {
        let script = try BridgeMessage.eventScript(#"a"b"#, payload: ["x": 1])
        #expect(script == #"window.wings?._emit("a\"b", {"x":1});"#)
        #expect(BridgeMessage.bridgeScript(invokeKey: "k").contains("window.wings"))
    }
}

@Suite("Assets")
struct AssetTests {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "wings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appending(path: "sub"), withIntermediateDirectories: true)
        try Data("<h1>hi</h1>".utf8).write(to: root.appending(path: "index.html"))
        try Data().write(to: root.appending(path: "sub/app.wasm"))
    }

    @Test func resolvesFilesInsideTheRootOnly() {
        let assets = AssetResolver(root: root)
        #expect(assets.file(for: "/")?.lastPathComponent == "index.html")
        #expect(assets.file(for: "/sub/app.wasm")?.lastPathComponent == "app.wasm")
        #expect(assets.file(for: "/missing.js") == nil)
        #expect(assets.file(for: "/../../etc/passwd") == nil)
        #expect(assets.file(for: "/sub/%2E%2E/%2E%2E/etc/hosts") == nil)
        #expect(assets.file(for: URL(string: "wings://app/sub/%2E%2E/%2E%2E/%2E%2E/%2E%2E/%2E%2E/%2E%2E/%2E%2E/etc/hosts")!.path) == nil)
        #expect(assets.file(for: "/sub") == nil) // folder without index.html
    }

    @Test func servesWasmWithTheRightMimeType() {
        #expect(AssetResolver.mimeType(for: URL(fileURLWithPath: "/a/b.wasm")) == "application/wasm")
        #expect(AssetResolver.mimeType(for: URL(fileURLWithPath: "/a/b.MJS")) == "text/javascript")
        #expect(AssetResolver.mimeType(for: URL(fileURLWithPath: "/a/b.xyz")) == "application/octet-stream")
        #expect(AssetResolver.mimeType(for: URL(fileURLWithPath: "/a/b.mp4")) == "video/mp4")
    }
}
