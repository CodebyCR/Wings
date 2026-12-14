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

    /// Source of the bridge script injected at document start, with the app's invoke key
    /// filled in. The key stays in the script's closure; page code can't read it.
    public static func bridgeScript(invokeKey: String) -> String {
        let key = String(decoding: (try? JSONEncoder().encode(invokeKey)) ?? Data(#""""#.utf8), as: UTF8.self)
        return bridgeTemplate.replacingOccurrences(of: "__WINGS_INVOKE_KEY__", with: key)
    }

    static var bridgeTemplate: String {
        guard let url = Bundle.module.url(forResource: "wings-bridge", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8)
        else { preconditionFailure("wings-bridge.js missing from the Wings bundle") }
        return source
    }
}
