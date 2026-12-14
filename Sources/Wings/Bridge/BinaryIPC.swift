//
//  BinaryIPC.swift
//  Wings
//
//  Binary commands: large payloads (images, files) travel as raw bytes over
//  `fetch("wings://ipc/<command>")` instead of JSON/Base64 through the message handler.
//  `wings.invokeBinary(name, body, args)` in the page; `commands.registerBinary` in Swift.
//
//  This file turns an HTTP-like request into a response (CORS, origin, key, routing), so the host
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

    /// Handles one request: answers CORS preflights, checks origin and key, runs the command.
    /// Errors come back as JSON `{ code, message }` with a 4xx/5xx status.
    public static func respond(
        to request: IPCRequest, registry: CommandRegistry, allowedOrigins: Set<Origin>, invokeKey: String
    ) async -> IPCResponse {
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

        func failure(_ status: Int, _ error: CommandError) -> IPCResponse {
            var headers = cors
            headers["Content-Type"] = "application/json"
            headers[errorHeader] = error.code
            let body = (try? JSONEncoder().encode(error)) ?? Data()
            return IPCResponse(status: status, headers: headers, body: body)
        }

        guard let origin, allowedOrigins.contains(origin) else {
            let shown = request.header("Origin") ?? "unknown"
            return failure(403, CommandError(code: "forbidden_origin", message: "Commands can't be invoked from '\(shown)'."))
        }
        if request.method == "OPTIONS" {
            return IPCResponse(status: 204, headers: cors, body: Data())
        }
        guard request.method == "POST" else {
            return failure(405, CommandError(code: "method_not_allowed", message: "Use POST for wings://ipc."))
        }
        guard let key = request.header(keyHeader), constantTimeEquals(key, invokeKey) else {
            return failure(403, CommandError(code: "invalid_invoke_key", message: "The invoke key is missing or wrong."))
        }
        guard request.url.host()?.lowercased() == host else {
            return failure(404, CommandError(code: "unknown_command", message: "Not an IPC URL: \(request.url.absoluteString)"))
        }
        let command = String(request.url.path(percentEncoded: false).drop(while: { $0 == "/" }))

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
