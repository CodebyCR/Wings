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
        return file(for: request.url)
    }

    /// The response for a page/asset URL.
    public func file(for url: URL) -> IPCResponse {
        guard url.host()?.lowercased() == appHost,
              let file = assets.file(for: url.path), let data = try? Data(contentsOf: file) else {
            return IPCResponse(status: 404, headers: ["Content-Type": "text/plain"], body: Data("Not found".utf8))
        }
        var headers = [
            "Content-Type": AssetResolver.mimeType(for: file),
            "Content-Length": String(data.count),
            "Cache-Control": "no-cache"
        ]
        headers["Content-Security-Policy"] = contentSecurityPolicy
        return IPCResponse(status: 200, headers: headers, body: data)
    }
}
