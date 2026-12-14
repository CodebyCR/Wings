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
    public var command: String
    /// JSON text exactly as `JSON.stringify` produced it in the page.
    public var argumentsJSON: String
    /// Security origin of the frame that sent the call (`wings://app`); nil if the host can't tell.
    public var origin: URL?
    public var isMainFrame: Bool
    /// The key the bridge script was given; nil when the sender didn't provide one.
    public var invokeKey: String?

    public init(command: String, argumentsJSON: String = "{}", origin: URL?, isMainFrame: Bool, invokeKey: String?) {
        self.command = command
        self.argumentsJSON = argumentsJSON
        self.origin = origin
        self.isMainFrame = isMainFrame
        self.invokeKey = invokeKey
    }

    /// Builds a request from the message body the bridge script posts:
    /// `{ command, arguments, key }`. Returns nil if `command` is missing.
    public init?(body: Any, origin: URL?, isMainFrame: Bool) {
        guard let body = body as? [String: Any], let command = body["command"] as? String else { return nil }
        self.init(
            command: command,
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

/// Checks an `InvokeRequest` and runs the command if it passes.
public struct Dispatcher: Sendable {
    public let registry: CommandRegistry
    public let allowedOrigins: Set<Origin>
    public let invokeKey: String

    public init(registry: CommandRegistry, allowedOrigins: Set<Origin>, invokeKey: String) {
        self.registry = registry
        self.allowedOrigins = allowedOrigins
        self.invokeKey = invokeKey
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
        return nil
    }

    /// Runs the request and returns the JSON reply for the bridge script.
    public func dispatch(_ request: InvokeRequest) async -> String {
        if let refusal = check(request) {
            return BridgeMessage.errorReply(refusal)
        }
        return await BridgeMessage.reply(
            command: request.command, argumentsJSON: request.argumentsJSON, registry: registry
        )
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
