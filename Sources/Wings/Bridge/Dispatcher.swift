//
//  Dispatcher.swift
//  Wings
//
//  Every `wings.invoke` becomes an `InvokeRequest` and runs through the `Dispatcher`, which
//  checks where it came from before any command sees it. Platform independent: a host only
//  builds the request (origin, frame, key) from its webview's message, so the security rules
//  are tested without a window.
//

import Foundation

/// One call from the page, as the host received it.
public struct InvokeRequest: Sendable, Equatable {
    /// What the page asks for.
    public enum Kind: Sendable, Equatable {
        /// `wings.invoke(command, args)`
        case invoke
        /// `wings.emit(event, payload)`: `command` is the event name, `argumentsJSON` the payload.
        case emit
        /// First `next()` of `wings.stream(command, args)`.
        case streamOpen
        /// Following `next()` calls of an open stream.
        case streamNext(Int)
        /// `break`/`return()` in the page, or the iterator was garbage collected.
        case streamCancel(Int)
    }

    public var kind: Kind
    /// Command or stream name; the event name for `.emit`; empty for `.streamNext`/`.streamCancel`.
    public var command: String
    /// JSON text exactly as `JSON.stringify` produced it in the page.
    public var argumentsJSON: String
    /// Security origin of the frame that sent the call (`wings://app`); nil if the host can't tell.
    public var origin: URL?
    public var isMainFrame: Bool
    /// The key the bridge script was given; nil when the sender didn't provide one.
    public var invokeKey: String?

    public init(
        _ kind: Kind = .invoke, command: String, argumentsJSON: String = "{}",
        origin: URL?, isMainFrame: Bool, invokeKey: String?
    ) {
        self.kind = kind
        self.command = command
        self.argumentsJSON = argumentsJSON
        self.origin = origin
        self.isMainFrame = isMainFrame
        self.invokeKey = invokeKey
    }

    /// Builds a request from the message body the bridge script posts:
    /// `{ kind?, command, arguments, stream?, key }`. Returns nil for malformed bodies.
    public init?(body: Any, origin: URL?, isMainFrame: Bool) {
        guard let body = body as? [String: Any] else { return nil }
        let stream = (body["stream"] as? NSNumber).map(\.intValue)
        let kind: Kind
        switch body["kind"] as? String ?? "invoke" {
        case "invoke": kind = .invoke
        case "emit": kind = .emit
        case "stream.open": kind = .streamOpen
        case "stream.next":
            guard let stream else { return nil }
            kind = .streamNext(stream)
        case "stream.cancel":
            guard let stream else { return nil }
            kind = .streamCancel(stream)
        default: return nil
        }
        let command = body["command"] as? String
        switch kind {
        case .invoke, .emit, .streamOpen: guard command != nil else { return nil }
        case .streamNext, .streamCancel: break
        }
        self.init(
            kind,
            command: command ?? "",
            argumentsJSON: body["arguments"] as? String ?? "{}",
            origin: origin,
            isMainFrame: isMainFrame,
            invokeKey: body["key"] as? String
        )
    }
}

/// An origin (scheme, host, port) that may invoke commands. Compared exactly, so
/// `wings://app.evil` or `https://app` never pass for `wings://app`.
public struct Origin: Sendable, Hashable, CustomStringConvertible {
    public let scheme: String
    public let host: String
    public let port: Int?

    public init(scheme: String, host: String, port: Int? = nil) {
        self.scheme = scheme.lowercased()
        self.host = host.lowercased()
        self.port = port
    }

    /// The origin of `url`, or nil for URLs without scheme or host (`about:blank`, `data:` …).
    public init?(_ url: URL) {
        guard let scheme = url.scheme, let host = url.host(percentEncoded: false), !host.isEmpty else { return nil }
        self.init(scheme: scheme, host: host, port: url.port)
    }

    public var description: String {
        "\(scheme)://\(host)" + (port.map { ":\($0)" } ?? "")
    }
}

/// Checks an `InvokeRequest` and runs it if it passes: a command, an event or a stream step.
public struct Dispatcher: Sendable {
    public let registry: CommandRegistry
    public let events: EventHub
    public let streams: StreamTable
    public let allowedOrigins: Set<Origin>
    public let invokeKey: String
    /// What this window's page may call.
    public let capabilities: Capabilities
    /// The window whose page calls; handlers see it as `CommandContext.current`.
    public let windowLabel: String?

    public init(
        registry: CommandRegistry, events: EventHub = EventHub(), streams: StreamTable = StreamTable(),
        allowedOrigins: Set<Origin>, invokeKey: String, capabilities: Capabilities = .all, windowLabel: String? = nil
    ) {
        self.registry = registry
        self.events = events
        self.streams = streams
        self.allowedOrigins = allowedOrigins
        self.invokeKey = invokeKey
        self.capabilities = capabilities
        self.windowLabel = windowLabel
    }

    /// A fresh random key (256 bit, hex) for one app instance.
    public static func makeInvokeKey() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<4).map { _ in String(generator.next() as UInt64, radix: 16).leftPadded(to: 16) }.joined()
    }

    /// Why a request is refused before any command runs.
    public func check(_ request: InvokeRequest) -> CommandError? {
        guard request.isMainFrame else {
            return CommandError(code: "forbidden_frame", message: "Commands can only be invoked from the main frame.")
        }
        guard let url = request.origin, let origin = Origin(url), allowedOrigins.contains(origin) else {
            let shown = request.origin?.absoluteString ?? "unknown"
            return CommandError(code: "forbidden_origin", message: "Commands can't be invoked from '\(shown)'.")
        }
        guard let key = request.invokeKey, constantTimeEquals(key, invokeKey) else {
            return CommandError(code: "invalid_invoke_key", message: "The invoke key is missing or wrong.")
        }
        return switch request.kind {
        case .invoke, .streamOpen: capabilities.refusal(command: request.command)
        case .emit: capabilities.refusal(event: request.command)
        case .streamNext, .streamCancel: nil // the stream table is this window's own
        }
    }

    /// Runs the request and returns the JSON reply for the bridge script.
    public func dispatch(_ request: InvokeRequest) async -> String {
        await dispatch(request, page: streams.currentPage)
    }

    /// `page`: the page that sent the request (`StreamTable.currentPage` when it arrived). A stream it
    /// opens belongs to that page, even if the page is gone by the time the command has started it.
    func dispatch(_ request: InvokeRequest, page: Int) async -> String {
        await withContext { await run(request, page: page) }
    }

    /// Runs `body` with this window as `CommandContext.current`.
    func withContext<Result: Sendable>(_ body: nonisolated(nonsending) () async -> Result) async -> Result {
        await CommandContext.$current.withValue(windowLabel.map(CommandContext.init(windowLabel:)), operation: body)
    }

    private func run(_ request: InvokeRequest, page: Int) async -> String {
        if let refusal = check(request) {
            return BridgeMessage.errorReply(refusal)
        }
        let arguments = Data(request.argumentsJSON.utf8)
        do {
            switch request.kind {
            case .invoke:
                return BridgeMessage.okReply(try await registry.invoke(request.command, arguments: arguments))
            case .emit:
                try await events.deliver(request.command, payloadJSON: request.argumentsJSON)
                return BridgeMessage.okReply(Data("null".utf8))
            case .streamOpen:
                let cursor = try await registry.openStream(request.command, arguments: arguments)
                let id = try await streams.open(cursor, page: page)
                return BridgeMessage.okReply(Data(#"{"id":\#(id)}"#.utf8))
            case .streamNext(let id):
                guard let element = try await streams.next(id) else {
                    return BridgeMessage.okReply(Data(#"{"done":true}"#.utf8))
                }
                return BridgeMessage.okReply(Data(#"{"done":false,"value":"#.utf8) + element + Data("}".utf8))
            case .streamCancel(let id):
                await streams.cancel(id)
                return BridgeMessage.okReply(Data("null".utf8))
            }
        } catch {
            return BridgeMessage.errorReply(error)
        }
    }

    private func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8), b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

private extension String {
    func leftPadded(to length: Int) -> String {
        String(repeating: "0", count: max(0, length - count)) + self
    }
}
