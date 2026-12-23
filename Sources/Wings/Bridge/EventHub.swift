//
//  EventHub.swift
//  Wings
//
//  Events from the page to Swift: `wings.emit(name, payload)` in JavaScript reaches the handlers
//  registered with `events.listen(name) { (payload: T) in … }`. Platform independent.
//

import Foundation

/// The rule for event names, in both directions and on both sides (Swift and `wings-bridge.js`):
/// letters, digits, `-`, `/`, `:` and `_`, at least one character.
public enum EventName {
    public static let allowedCharacters = "A-Za-z0-9-/:_"

    public static func isValid(_ name: String) -> Bool {
        !name.isEmpty && name.unicodeScalars.allSatisfy { scalar in
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9", "-", "/", ":", "_": true
            default: false
            }
        }
    }
}

/// Cancels an event listener when you call `cancel()`.
public final class EventSubscription: Sendable {
    private let onCancel: @Sendable () -> Void

    init(onCancel: @escaping @Sendable () -> Void) {
        self.onCancel = onCancel
    }

    public func cancel() {
        onCancel()
    }
}

/// Holds the Swift listeners for events the page emits.
public final class EventHub: @unchecked Sendable {
    typealias RawListener = @Sendable (Data) async throws(CommandError) -> Void

    private let lock = NSLock()
    private var listeners: [String: [UUID: RawListener]] = [:]

    public init() {}

    /// Calls `handler` with the decoded payload each time the page emits `event`.
    /// The page's `wings.emit` promise resolves once every handler has returned.
    ///
    /// Events of a window are handled one after another, in the order the page sent them, whatever their
    /// names. So a slow handler holds up all later events of that window: return quickly and start long
    /// work in a `Task`. Never wait in a handler for something the page does after another `wings.emit`.
    /// - Precondition: `event` follows `EventName` (letters, digits, `-/:_`).
    @discardableResult
    public func listen<Payload: Decodable & Sendable>(
        _ event: String,
        _ handler: @escaping @Sendable (Payload) async -> Void
    ) -> EventSubscription {
        precondition(EventName.isValid(event), "Invalid event name '\(event)': use only \(EventName.allowedCharacters).")
        let raw: RawListener = { (data: Data) async throws(CommandError) -> Void in
            let payload: Payload
            do {
                payload = try JSONDecoder().decode(Payload.self, from: data)
            } catch {
                throw CommandError(code: "invalid_payload", message: "Payload for event '\(event)' could not be decoded: \(error)")
            }
            await handler(payload)
        }
        let id = UUID()
        lock.withLock { listeners[event, default: [:]][id] = raw }
        return EventSubscription { [weak self] in
            self?.lock.withLock { _ = self?.listeners[event]?.removeValue(forKey: id) }
        }
    }

    /// Listens to a typed event from a shared module: `app.events.listen(Saved.self) { saved in … }`.
    @discardableResult
    public func listen<Event: WingsEvent & Decodable>(
        _ event: Event.Type,
        _ handler: @escaping @Sendable (Event) async -> Void
    ) -> EventSubscription {
        listen(Event.name) { (payload: Event) in await handler(payload) }
    }

    /// Number of listeners for `event`.
    public func listenerCount(for event: String) -> Int {
        lock.withLock { listeners[event]?.count ?? 0 }
    }

    /// Delivers an event from the page. Events nobody listens to are dropped silently.
    /// Every listener runs, even if an earlier one can't decode the payload; the first error is thrown.
    public func deliver(_ event: String, payloadJSON: String) async throws(CommandError) {
        guard EventName.isValid(event) else {
            throw CommandError(code: "invalid_event_name", message: "Invalid event name '\(event)': use only \(EventName.allowedCharacters).")
        }
        let current = lock.withLock { Array((listeners[event] ?? [:]).values) }
        let data = Data((payloadJSON.isEmpty ? "null" : payloadJSON).utf8)
        var firstError: CommandError?
        for listener in current {
            do {
                try await listener(data)
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError { throw firstError }
    }
}
