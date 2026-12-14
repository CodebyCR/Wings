import Foundation
import Testing
@testable import Wings

/// Security cases for `Dispatcher`, without a window (after Tauri's `assert_ipc_response`
/// and `windows_custom_protocol_rejects_spoofed_domain`).
@Suite("Dispatcher")
struct DispatcherTests {
    static let key = "test-invoke-key"
    static let appOrigin = Origin(scheme: "wings", host: "app")

    let dispatcher: Dispatcher

    init() {
        let registry = CommandRegistry()
        registry.register("ping") { "pong" }
        dispatcher = Dispatcher(registry: registry, allowedOrigins: [Self.appOrigin], invokeKey: Self.key)
    }

    func request(
        _ command: String = "ping", origin: String? = "wings://app", mainFrame: Bool = true, key: String? = key
    ) -> InvokeRequest {
        InvokeRequest(
            command: command, origin: origin.flatMap(URL.init(string:)), isMainFrame: mainFrame, invokeKey: key
        )
    }

    enum Outcome: Equatable {
        case success(String)
        case failure(String)
    }

    /// Dispatches and returns `value` on success or the error code on refusal/failure.
    func outcome(_ request: InvokeRequest) async throws -> Outcome {
        let reply = await dispatcher.dispatch(request)
        let object = try #require(JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
        if object["ok"] as? Bool == true {
            return .success(try #require(object["value"] as? String))
        }
        return .failure(try #require((object["error"] as? [String: Any])?["code"] as? String))
    }

    @Test func ownOriginWithKeyRunsTheCommand() async throws {
        #expect(try await outcome(request()) == .success("pong"))
        #expect(try await outcome(request(origin: "wings://app/index.html")) == .success("pong"))
        #expect(try await outcome(request(origin: "WINGS://APP")) == .success("pong"))
    }

    @Test(arguments: [
        "wings://evil",            // other host on our scheme
        "wings://app.evil",        // suffix spoofing
        "wings://evil.app",        // prefix spoofing
        "wings://app:8080",        // other port
        "wings://app@evil",        // userinfo trick: host is "evil"
        "https://app",             // other scheme, same host
        "http://wings.app",
        "https://evil.com",
        "http://localhost:5173",   // dev server (only allowed in dev mode, #2)
        "file:///Users/x/index.html",
        "about:blank",
        "data:text/html,hi",
        "null",
    ])
    func foreignOriginsAreRefused(origin: String) async throws {
        #expect(try await outcome(request(origin: origin)) == .failure("forbidden_origin"))
    }

    @Test func missingOriginIsRefused() async throws {
        #expect(try await outcome(request(origin: nil)) == .failure("forbidden_origin"))
    }

    @Test func subframesAreRefusedEvenFromOurOrigin() async throws {
        #expect(try await outcome(request(mainFrame: false)) == .failure("forbidden_frame"))
    }

    @Test(arguments: [nil, "", "wrong", key + "x", String(key.dropLast()), key.uppercased()])
    func missingOrWrongKeyIsRefused(key: String?) async throws {
        #expect(try await outcome(request(key: key)) == .failure("invalid_invoke_key"))
    }

    @Test func checksRunBeforeCommandLookup() async throws {
        // A foreign page must not learn which commands exist.
        #expect(try await outcome(request("missing", origin: "https://evil.com")) == .failure("forbidden_origin"))
        #expect(try await outcome(request("missing")) == .failure("unknown_command"))
    }

    @Test func parsesTheBridgeMessageBody() throws {
        let origin = URL(string: "wings://app")
        let parsed = try #require(InvokeRequest(
            body: ["command": "ping", "arguments": #"{"a":1}"#, "key": "k"], origin: origin, isMainFrame: true
        ))
        #expect(parsed == InvokeRequest(
            command: "ping", argumentsJSON: #"{"a":1}"#, origin: origin, isMainFrame: true, invokeKey: "k"
        ))
        let minimal = try #require(InvokeRequest(body: ["command": "ping"], origin: nil, isMainFrame: false))
        #expect(minimal.argumentsJSON == "{}")
        #expect(minimal.invokeKey == nil)
        #expect(InvokeRequest(body: ["arguments": "{}"], origin: origin, isMainFrame: true) == nil)
        #expect(InvokeRequest(body: "ping", origin: origin, isMainFrame: true) == nil)
    }

    @Test func invokeKeysAreRandomAndLongEnough() {
        let keys = (0..<100).map { _ in Dispatcher.makeInvokeKey() }
        #expect(Set(keys).count == keys.count)
        #expect(keys.allSatisfy { $0.count == 64 && $0.allSatisfy(\.isHexDigit) })
    }

    @Test func bridgeScriptCarriesTheKeyAsAStringLiteral() {
        let script = BridgeMessage.bridgeScript(invokeKey: #"a"b"#)
        #expect(script.contains(#"const key = "a\"b";"#))
        #expect(!script.contains("__WINGS_INVOKE_KEY__"))
    }
}
