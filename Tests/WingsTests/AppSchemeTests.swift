import Foundation
import Testing
@testable import Wings

/// `wings://app` files without a window: names, ranges, status codes.
@Suite("App scheme")
struct AppSchemeTests {
    let scheme: AppScheme

    init() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "wings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("0123456789".utf8).write(to: root.appending(path: "ten.txt"))
        try Data().write(to: root.appending(path: "empty.txt"))
        try Data("percent".utf8).write(to: root.appending(path: "50%25 off.txt"))
        let dispatcher = Dispatcher(registry: CommandRegistry(), allowedOrigins: [WingsApp.appOrigin], invokeKey: "k")
        scheme = AppScheme(
            assets: AssetResolver(root: root), appHost: "app", contentSecurityPolicy: "csp", ipc: IPCEndpoint(dispatcher: dispatcher)
        )
    }

    func get(_ path: String, method: String = "GET", _ headers: [String: String] = [:]) throws -> IPCResponse {
        let request = IPCRequest(method: method, url: URL(string: "wings://app/\(path)")!, headers: headers)
        return try #require(scheme.handle(request) { _ in })
    }

    @Test func decodesThePathOnce() throws {
        #expect(try get("50%2525%20off.txt").body == Data("percent".utf8))
        #expect(try get("50%25%20off.txt").status == 404)
    }

    @Test func servesWholeFiles() throws {
        let response = try get("ten.txt")
        #expect(response.status == 200 && response.body == Data("0123456789".utf8))
        #expect(response.headers["Content-Length"] == "10" && response.headers["Accept-Ranges"] == "bytes")
        #expect(response.headers["Content-Security-Policy"] == "csp")
        let empty = try get("empty.txt")
        #expect(empty.status == 200 && empty.body.isEmpty)
    }

    @Test(arguments: [
        ("bytes=0-1", "01", "0-1"), ("bytes=8-", "89", "8-9"), ("bytes=-3", "789", "7-9"),
        ("bytes=5-99", "56789", "5-9"), ("bytes=-99", "0123456789", "0-9"), ("Bytes = 4-4", "4", "4-4"),
    ])
    func servesParts(range: String, body: String, contentRange: String) throws {
        let response = try get("ten.txt", ["range": range])
        #expect(response.status == 206)
        #expect(String(decoding: response.body, as: UTF8.self) == body)
        #expect(response.headers["Content-Range"] == "bytes \(contentRange)/10")
        #expect(response.headers["Content-Length"] == String(body.count))
    }

    @Test(arguments: ["bytes=10-", "bytes=-0", "bytes=99-100"])
    func refusesRangesBehindTheEnd(range: String) throws {
        let response = try get("ten.txt", ["Range": range])
        #expect(response.status == 416 && response.body.isEmpty)
        #expect(response.headers["Content-Range"] == "bytes */10")
        #expect(try get("empty.txt", ["Range": "bytes=0-"]).status == 416)
    }

    @Test(arguments: ["bytes=0-1,3-4", "items=0-1", "bytes=5-2", "bytes=a-b", "bytes=-", "bytes", "", "bytes=+1-2",
                      "bytes=99999999999999999999-"])
    func ignoresWhatItDoesNotSupport(range: String) throws {
        #expect(try get("ten.txt", ["Range": range]).status == 200)
    }

    @Test func handlesTheLargestNumbers() throws {
        #expect(try get("ten.txt", ["Range": "bytes=1-\(UInt64.max)"]).body.count == 9)
        #expect(try get("ten.txt", ["Range": "bytes=\(UInt64.max)-"]).status == 416)
    }

    @Test func rangesNeedGetAndNoValidator() throws {
        #expect(try get("ten.txt", method: "POST", ["Range": "bytes=0-1"]).status == 200)
        #expect(try get("ten.txt", ["Range": "bytes=0-1", "If-Range": "\"tag\""]).status == 200)
    }
}
