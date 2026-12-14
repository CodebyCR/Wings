//
//  Wings.swift
//  WingsClient
//
//  Typed access to the Wings bridge (`window.wings`) from Swift compiled to WebAssembly. Commands
//  and events are the shared `WingsCommand`/`WingsEvent` types, so host and frontend agree on names
//  and shapes at compile time; values cross as JavaScript objects (no JSON strings in app code).
//

import JavaScriptEventLoop
import JavaScriptKit
@_exported import WingsShared

/// A failed call: the host's `{ code, message }`, or a client-side problem (`no_host`, `invalid_output`…).
public struct WingsError: Error, Sendable, Equatable, CustomStringConvertible {
    public var code: String
    public var message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }

    public var description: String { "\(code): \(message)" }
}

public enum Wings {
    /// Installs JavaScriptKit's event loop as Swift's executor. Call once, first thing in `main`,
    /// before any `Task` is created.
    public static func installEventLoop() {
        JavaScriptEventLoop.installGlobalExecutor()
    }

    /// Calls a command on the host and returns its typed result.
    public nonisolated static func invoke<Command: WingsCommand & Encodable>(
        _ command: Command
    ) async throws(WingsError) -> Command.Output where Command.Output: Decodable {
        let value = try await call("invoke", Command.name, command)
        do {
            return try JSValueDecoder().decode(Command.Output.self, from: value)
        } catch {
            throw WingsError(code: "invalid_output", message: "'\(Command.name)' returned something that isn't \(Command.Output.self): \(error)")
        }
    }

    /// Sends an event to the host's listeners; returns once they ran.
    public nonisolated static func emit<Event: WingsEvent & Encodable>(_ event: Event) async throws(WingsError) {
        _ = try await call("emit", Event.name, event)
    }

    /// Listens to an event the host emits (`app.emit(event)`). Keep the subscription; `cancel()` stops it.
    public static func listen<Event: WingsEvent & Decodable>(
        _ event: Event.Type,
        _ handler: @escaping (Event) -> Void
    ) -> WingsSubscription {
        let closure = JSClosure { arguments in
            if let payload = arguments.first, let decoded = try? JSValueDecoder().decode(Event.self, from: payload) {
                handler(decoded)
            }
            return .undefined
        }
        guard let wings = JSObject.global.wings.object, let listen = wings.listen.object else {
            return WingsSubscription(closure: closure, stop: nil)
        }
        let stop = listen(this: wings, Event.name, closure).object
        return WingsSubscription(closure: closure, stop: stop)
    }

    /// The host's events of one type as an async sequence, e.g. in ElementaryUI's `.task`:
    /// `for await reset in Wings.events(CounterReset.self) { … }`. Ends the listener when the loop ends.
    public static func events<Event: WingsEvent & Decodable>(_ event: Event.Type) -> AsyncStream<Event> {
        AsyncStream { continuation in
            // WebAssembly runs on one thread; the subscription never leaves it.
            nonisolated(unsafe) let subscription = listen(event) { continuation.yield($0) }
            continuation.onTermination = { _ in subscription.cancel() }
        }
    }

    private nonisolated static func call(
        _ method: String, _ name: String, _ argument: some Encodable
    ) async throws(WingsError) -> JSValue {
        guard let wings = JSObject.global.wings.object, let function = wings[method].object else {
            throw WingsError(code: "no_host", message: "Not running inside a Wings host (window.wings is missing).")
        }
        let encoded: JSValue
        do {
            encoded = try JSValueEncoder().encode(argument)
        } catch {
            throw WingsError(code: "invalid_arguments", message: "Couldn't encode the arguments for '\(name)': \(error)")
        }
        guard let promise = JSPromise.construct(from: function(this: wings, name, encoded)) else {
            throw WingsError(code: "no_host", message: "wings.\(method) didn't return a promise.")
        }
        do {
            return try await promise.value
        } catch {
            throw WingsError(rejection: error.thrownValue)
        }
    }
}

/// Keeps a `Wings.listen` handler alive until `cancel()`.
public final class WingsSubscription {
    private var closure: JSClosure?
    private let stop: JSObject?

    init(closure: JSClosure, stop: JSObject?) {
        self.closure = closure
        self.stop = stop
    }

    public func cancel() {
        _ = stop?()
        closure = nil
    }
}

extension WingsError {
    /// A rejected `wings.invoke` promise: `{ code, message }` from the host, or a JavaScript error.
    init(rejection value: JSValue) {
        if let code = value.code.string {
            self.init(code: code, message: value.message.string ?? "")
        } else {
            self.init(code: "js_error", message: value.message.string ?? value.description)
        }
    }
}
