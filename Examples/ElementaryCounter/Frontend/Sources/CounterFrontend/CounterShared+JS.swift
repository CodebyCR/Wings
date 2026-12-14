//
//  Conversions between the shared types and JavaScript objects. Embedded Swift has no Codable, so
//  these are written by hand for now; the field names must match the host's Codable JSON
//  (checked by CounterSharedTests and the page specs). An @Command macro (M3) or swift-serialization
//  (Swift 6.5) will replace them.
//

import CounterShared
import JavaScriptKit

extension CounterChanged: ConvertibleToJSValue {
    public var jsValue: JSValue {
        let object = JSObject()
        object.count = .number(Double(count))
        return .object(object)
    }
}

extension CounterStats: ConstructibleFromJSValue {
    public static func construct(from value: JSValue) -> CounterStats? {
        guard let lastCount = value.lastCount.number, let changes = value.changes.number else { return nil }
        return CounterStats(lastCount: Int(lastCount), changes: Int(changes))
    }
}

/// Sends a typed event to the Wings host (`wings.emit` in the page).
func emit(_ event: String, _ payload: some ConvertibleToJSValue) {
    guard let wings = JSObject.global.wings.object, let emit = wings.emit.function else { return }
    _ = emit(this: wings, event, payload)
}
