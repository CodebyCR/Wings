//
//  BridgeMessage.swift
//  Wings
//
//  The wire format between `wings-bridge.js` and the host. Kept host independent so a
//  future Linux/Windows host can reuse it unchanged.
//

import Foundation

public enum BridgeMessage {
    /// Handles one `wings.invoke` call and returns the JSON reply the bridge script expects:
    /// `{ "ok": true, "value": … }` or `{ "ok": false, "error": { code, message } }`.
    public static func reply(
        command: String, argumentsJSON: String, registry: CommandRegistry
    ) async -> String {
        do {
            let result = try await registry.invoke(command, arguments: Data(argumentsJSON.utf8))
            return #"{"ok":true,"value":"# + String(decoding: result, as: UTF8.self) + "}"
        } catch {
            return errorReply(error)
        }
    }

    /// `{ "ok": true, "value": … }` with `value` already encoded as JSON.
    public static func okReply(_ value: Data) -> String {
        #"{"ok":true,"value":"# + String(decoding: value, as: UTF8.self) + "}"
    }

    /// `{ "ok": false, "error": { code, message } }` for a refused or failed call.
    public static func errorReply(_ error: CommandError) -> String {
        let encoded = (try? JSONEncoder().encode(error)).map { String(decoding: $0, as: UTF8.self) }
        return #"{"ok":false,"error":"# + (encoded ?? #"{"code":"internal","message":"Encoding failed"}"#) + "}"
    }

    /// JavaScript that delivers an event to `wings.listen` callbacks.
    public static func eventScript<Payload: Encodable>(_ event: String, payload: Payload) throws -> String {
        let name = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
        let body = String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
        return "window.wings?._emit(\(name), \(body));"
    }

    /// Source of the bridge script injected at document start, with the app's invoke key and the
    /// transport filled in. The key stays in the script's closure; page code can't read it.
    public static func bridgeScript(invokeKey: String, transport: BridgeTransport = .message) -> String {
        let key = String(decoding: (try? JSONEncoder().encode(invokeKey)) ?? Data(#""""#.utf8), as: UTF8.self)
        return bridgeTemplate
            .replacingOccurrences(of: "__WINGS_INVOKE_KEY__", with: key)
            .replacingOccurrences(of: "__WINGS_TRANSPORT__", with: "\"\(transport.rawValue)\"")
    }

    static var bridgeTemplate: String {
        guard let url = Bundle.module.url(forResource: "wings-bridge", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8)
        else { preconditionFailure("wings-bridge.js missing from the Wings bundle") }
        return source
    }
}

/// How bridge messages travel from the page to the host. The format, the checks (`Dispatcher`)
/// and the replies are the same; only the carrier differs per webview.
public enum BridgeTransport: String, Sendable, CaseIterable {
    /// The webview's message handler with a reply (`WKScriptMessageHandlerWithReply` on macOS).
    /// Fastest where it exists, and the host knows the sending frame.
    case message
    /// `POST wings://ipc/` through the host's scheme handler. Works wherever a custom scheme can
    /// answer requests; the origin comes from the `Origin` header.
    case fetch

    /// Environment variable that forces a transport (`WINGS_TRANSPORT=fetch`), e.g. to run the page
    /// specs over the fetch path on macOS.
    public static let environmentVariable = "WINGS_TRANSPORT"

    /// The forced transport, else `platformDefault`.
    public static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment, platformDefault: BridgeTransport
    ) -> BridgeTransport {
        environment[environmentVariable].flatMap(BridgeTransport.init(rawValue:)) ?? platformDefault
    }
}
