//
//  AppScheme.swift
//  Wings
//
//  Answers every request of the `wings://` scheme, whatever the webview: `wings://app/<path>` from the
//  frontend folder (with the app's CSP), `wings://ipc/…` through the `IPCEndpoint`. Any other host
//  (`wings://evil/`) gets a 404, so it never becomes a second origin. Platform independent: a host
//  copies the request in and the response out.
//

import Foundation

public struct AppScheme: Sendable {
    public let assets: AssetResolver
    /// Host of the app's pages ("app").
    public let appHost: String
    public let contentSecurityPolicy: String?
    public let ipc: IPCEndpoint

    public init(assets: AssetResolver, appHost: String, contentSecurityPolicy: String?, ipc: IPCEndpoint) {
        self.assets = assets
        self.appHost = appHost
        self.contentSecurityPolicy = contentSecurityPolicy
        self.ipc = ipc
    }

    /// Answers `request`: files right away (the return value), IPC later through `reply` (then the
    /// return value is nil). Call it synchronously, in the order requests arrive.
    public func handle(_ request: IPCRequest, reply: @escaping @Sendable (IPCResponse) async -> Void) -> IPCResponse? {
        if request.url.host()?.lowercased() == BinaryIPC.host {
            ipc.handle(request, reply: reply)
            return nil
        }
        // `If-Range` asks to compare a validator (ETag, date); we send none, so the whole file is the answer.
        let range = request.method == "GET" && request.header("If-Range") == nil ? request.header("Range") : nil
        return file(for: request.url, range: range)
    }

    /// The response for a page/asset URL. `range` is the request's `Range` header: media elements load
    /// and seek with it, and only that part of the file is read.
    public func file(for url: URL, range: String? = nil) -> IPCResponse {
        guard url.host()?.lowercased() == appHost,
              let file = assets.file(for: url.path), let handle = try? FileHandle(forReadingFrom: file) else {
            return IPCResponse(status: 404, headers: ["Content-Type": "text/plain"], body: Data("Not found".utf8))
        }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return Self.unreadable }

        var headers = [
            "Content-Type": AssetResolver.mimeType(for: file),
            "Accept-Ranges": "bytes",
            "Cache-Control": "no-cache"
        ]
        headers["Content-Security-Policy"] = contentSecurityPolicy

        let status: Int
        let part: Range<UInt64>
        switch range.map({ ByteRange.parse($0, size: size) }) ?? .whole {
        case .whole:
            status = 200
            part = 0..<size
        case .part(let bytes):
            status = 206
            part = bytes
            headers["Content-Range"] = "bytes \(bytes.lowerBound)-\(bytes.upperBound - 1)/\(size)"
        case .unsatisfiable:
            headers["Content-Range"] = "bytes */\(size)"
            headers["Content-Length"] = "0"
            return IPCResponse(status: 416, headers: headers, body: Data())
        }
        guard let data = try? Self.read(part, from: handle) else { return Self.unreadable }
        headers["Content-Length"] = String(data.count)
        return IPCResponse(status: status, headers: headers, body: data)
    }

    private static func read(_ part: Range<UInt64>, from handle: FileHandle) throws -> Data {
        try handle.seek(toOffset: part.lowerBound)
        let data = try handle.read(upToCount: part.count) ?? Data()
        // The file shrank since its size was read (dev mode): the headers would lie.
        guard data.count == part.count else { throw CocoaError(.fileReadUnknown) }
        return data
    }

    private static var unreadable: IPCResponse {
        IPCResponse(status: 500, headers: ["Content-Type": "text/plain"], body: Data("Can't read the file".utf8))
    }
}
