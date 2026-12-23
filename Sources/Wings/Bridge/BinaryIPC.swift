//
//  BinaryIPC.swift
//  Wings
//
//  The page talks to Swift only through `fetch("wings://ipc/…")`, on every platform:
//  - `POST wings://ipc/` carries bridge messages (invoke, emit, streams) as JSON text, answered
//    with the JSON reply. A "simple" CORS request (text/plain, key in the body), so no preflight.
//  - `POST wings://ipc/<command>` carries binary commands: raw bytes instead of JSON/Base64.
//    `wings.invokeBinary(name, body, args)` in the page; `commands.registerBinary` in Swift.
//
//  This file turns an HTTP-like request into a response (CORS, origin, key, routing), so a host
//  only copies bytes in and out of its scheme handler and the rules are tested without a window.
//

import Foundation

/// Bytes plus their MIME type, in either direction.
public struct BinaryPayload: Sendable, Equatable {
    public var data: Data
    public var contentType: String

    public init(_ data: Data, contentType: String = "application/octet-stream") {
        self.data = data
        self.contentType = contentType
    }
}

/// A request to `wings://ipc/<command>`, as the host received it.
public struct IPCRequest: Sendable, Equatable {
    public var method: String
    public var url: URL
    /// Request headers; names are matched case-insensitively.
    public var headers: [String: String]
    public var body: Data

    public init(method: String, url: URL, headers: [String: String], body: Data = Data()) {
        self.method = method.uppercased()
        self.url = url
        self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        self.body = body
    }

    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

/// The answer the host hands back to the webview.
public struct IPCResponse: Sendable, Equatable {
    public var status: Int
    public var headers: [String: String]
    public var body: Data
}

public enum BinaryIPC {
    /// Host of the IPC endpoint: `wings://ipc/<command>`.
    public static let host = "ipc"
    public static let keyHeader = "X-Wings-Key"
    /// Command arguments as `encodeURIComponent(JSON.stringify(args))` (headers must be Latin-1).
    public static let argumentsHeader = "X-Wings-Arguments"
    /// Set on error responses so the page can tell a Wings error from an empty/odd success.
    public static let errorHeader = "X-Wings-Error"

    /// Whether `request` is a bridge message (`POST wings://ipc/`) rather than a binary command.
    public static func isBridgeMessage(_ request: IPCRequest) -> Bool {
        request.url.host()?.lowercased() == host && request.url.path(percentEncoded: false).allSatisfy { $0 == "/" }
    }

    /// Handles a bridge message or a binary command (see the file header).
    public static func respond(to request: IPCRequest, dispatcher: Dispatcher) async -> IPCResponse {
        await respond(to: request, dispatcher: dispatcher, page: dispatcher.streams.currentPage)
    }

    /// `page`: see `Dispatcher.dispatch(_:page:)`.
    static func respond(to request: IPCRequest, dispatcher: Dispatcher, page: Int) async -> IPCResponse {
        guard isBridgeMessage(request) else {
            return await dispatcher.withContext {
                await respond(
                    to: request, registry: dispatcher.registry, allowedOrigins: dispatcher.allowedOrigins,
                    invokeKey: dispatcher.invokeKey, capabilities: dispatcher.capabilities
                )
            }
        }
        let (cors, refusal) = gate(request, allowedOrigins: dispatcher.allowedOrigins)
        if let refusal { return refusal }
        // The key travels in the body: a custom header would make every call a preflighted request.
        guard let invoke = bridgeRequest(request) else {
            return failure(400, CommandError(code: "malformed_message", message: "Not a Wings bridge message."), cors: cors)
        }
        let reply = await dispatcher.dispatch(invoke, page: page)
        var headers = cors
        headers["Content-Type"] = "application/json"
        headers["Cache-Control"] = "no-store"
        return IPCResponse(status: 200, headers: headers, body: Data(reply.utf8))
    }

    /// The `InvokeRequest` inside a bridge message, with the origin from the `Origin` header. A
    /// fetch doesn't say which frame sent it: only the main frame's bridge script holds the key.
    static func bridgeRequest(_ request: IPCRequest) -> InvokeRequest? {
        guard let body = try? JSONSerialization.jsonObject(with: request.body) else { return nil }
        return InvokeRequest(body: body, origin: request.header("Origin").flatMap(URL.init(string:)), isMainFrame: true)
    }

    /// CORS headers for an allowed origin, or the response that ends the request: refused origin,
    /// preflight answer, wrong method.
    private static func gate(_ request: IPCRequest, allowedOrigins: Set<Origin>) -> (cors: [String: String], refusal: IPCResponse?) {
        // The page lives on another origin (wings://app or the dev server), so this is a CORS request.
        let origin = request.header("Origin").flatMap(URL.init(string:)).flatMap(Origin.init)
        var cors: [String: String] = ["Vary": "Origin"]
        if let origin, allowedOrigins.contains(origin), let raw = request.header("Origin") {
            cors["Access-Control-Allow-Origin"] = raw
            cors["Access-Control-Allow-Headers"] = "Content-Type, \(keyHeader), \(argumentsHeader)"
            cors["Access-Control-Allow-Methods"] = "POST"
            cors["Access-Control-Expose-Headers"] = "Content-Type, \(errorHeader)"
            cors["Access-Control-Max-Age"] = "600"
        }
        guard let origin, allowedOrigins.contains(origin) else {
            let shown = request.header("Origin") ?? "unknown"
            return (cors, failure(403, CommandError(code: "forbidden_origin", message: "Commands can't be invoked from '\(shown)'."), cors: cors))
        }
        if request.method == "OPTIONS" {
            return (cors, IPCResponse(status: 204, headers: cors, body: Data()))
        }
        guard request.method == "POST" else {
            return (cors, failure(405, CommandError(code: "method_not_allowed", message: "Use POST for wings://ipc."), cors: cors))
        }
        return (cors, nil)
    }

    private static func failure(_ status: Int, _ error: CommandError, cors: [String: String]) -> IPCResponse {
        var headers = cors
        headers["Content-Type"] = "application/json"
        headers[errorHeader] = error.code
        let body = (try? JSONEncoder().encode(error)) ?? Data()
        return IPCResponse(status: status, headers: headers, body: body)
    }

    /// Handles one binary command: answers CORS preflights, checks origin and key, runs the command.
    /// Errors come back as JSON `{ code, message }` with a 4xx/5xx status.
    public static func respond(
        to request: IPCRequest, registry: CommandRegistry, allowedOrigins: Set<Origin>, invokeKey: String,
        capabilities: Capabilities = .all
    ) async -> IPCResponse {
        let (cors, refusal) = gate(request, allowedOrigins: allowedOrigins)
        if let refusal { return refusal }
        func failure(_ status: Int, _ error: CommandError) -> IPCResponse {
            Self.failure(status, error, cors: cors)
        }
        guard let key = request.header(keyHeader), constantTimeEquals(key, invokeKey) else {
            return failure(403, CommandError(code: "invalid_invoke_key", message: "The invoke key is missing or wrong."))
        }
        guard request.url.host()?.lowercased() == host else {
            return failure(404, CommandError(code: "unknown_command", message: "Not an IPC URL: \(request.url.absoluteString)"))
        }
        let command = String(request.url.path(percentEncoded: false).drop(while: { $0 == "/" }))
        if let refusal = capabilities.refusal(command: command) { return failure(403, refusal) }

        let argumentsJSON = request.header(argumentsHeader).map { $0.removingPercentEncoding ?? $0 } ?? "{}"
        let body = BinaryPayload(request.body, contentType: request.header("Content-Type") ?? "application/octet-stream")
        do {
            let result = try await registry.invokeBinary(command, arguments: Data(argumentsJSON.utf8), body: body)
            var headers = cors
            headers["Content-Type"] = result.contentType
            headers["Content-Length"] = String(result.data.count)
            headers["Cache-Control"] = "no-store"
            return IPCResponse(status: 200, headers: headers, body: result.data)
        } catch {
            let status = switch error.code {
            case "unknown_command": 404
            case "invalid_arguments": 400
            default: 500
            }
            return failure(status, error)
        }
    }

    static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8), b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
