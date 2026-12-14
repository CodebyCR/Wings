import Foundation
import Testing
@testable import Wings

/// `wings://ipc` without a window: CORS, origin and key checks, routing, status codes.
@Suite("Binary IPC")
struct BinaryIPCTests {
    struct Scale: Codable, Sendable { var factor: Int }

    let registry = CommandRegistry()
    let origins: Set<Origin> = [Origin(scheme: "wings", host: "app"), Origin(scheme: "http", host: "localhost", port: 5173)]

    init() {
        registry.registerBinary("echo") { (body: BinaryPayload) in body }
        registry.registerBinary("repeat") { (args: Scale, body: BinaryPayload) in
            BinaryPayload(Data(repeating: body.data.first ?? 0, count: args.factor), contentType: "x-test/repeat")
        }
        registry.registerBinary("fail") { (_: BinaryPayload) -> BinaryPayload in
            throw CommandError(code: "nope", message: "Nope")
        }
        registry.register("json") { "not binary" }
    }

    func respond(
        _ path: String = "echo", method: String = "POST", origin: String? = "wings://app", key: String? = "k",
        arguments: String? = nil, contentType: String? = nil, body: Data = Data([1, 2, 3])
    ) async -> IPCResponse {
        var headers: [String: String] = [:]
        headers["Origin"] = origin
        headers["x-wings-key"] = key // lower case on purpose: header names are case-insensitive
        headers["X-Wings-Arguments"] = arguments
        headers["Content-Type"] = contentType
        let url = URL(string: path.contains("://") ? path : "wings://ipc/\(path)")!
        return await BinaryIPC.respond(
            to: IPCRequest(method: method, url: url, headers: headers, body: body),
            registry: registry, allowedOrigins: origins, invokeKey: "k"
        )
    }

    func code(_ response: IPCResponse) -> String? {
        (try? JSONDecoder().decode(CommandError.self, from: response.body))?.code
    }

    @Test func echoesBytesAndContentType() async {
        let response = await respond(contentType: "image/png", body: Data([0, 255, 7]))
        #expect(response.status == 200)
        #expect(response.body == Data([0, 255, 7]))
        #expect(response.headers["Content-Type"] == "image/png")
        #expect(response.headers["Access-Control-Allow-Origin"] == "wings://app")
        #expect(response.headers["Cache-Control"] == "no-store")
    }

    @Test func passesPercentEncodedArguments() async {
        let arguments = "{\"factor\":4}".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let response = await respond("repeat", arguments: arguments, body: Data([9]))
        #expect(response.status == 200)
        #expect(response.body == Data(repeating: 9, count: 4))
        #expect(response.headers["Content-Type"] == "x-test/repeat")
    }

    @Test func answersPreflightsForAllowedOriginsOnly() async {
        let preflight = await respond(method: "OPTIONS", origin: "http://localhost:5173", key: nil)
        #expect(preflight.status == 204)
        #expect(preflight.headers["Access-Control-Allow-Origin"] == "http://localhost:5173")
        #expect(preflight.headers["Access-Control-Allow-Headers"]?.contains("X-Wings-Key") == true)

        let foreign = await respond(method: "OPTIONS", origin: "https://evil.com", key: nil)
        #expect(foreign.status == 403)
        #expect(foreign.headers["Access-Control-Allow-Origin"] == nil)
    }

    @Test(arguments: [nil, "https://evil.com", "wings://evil", "http://localhost:5174", "null", "wings://app.evil"])
    func refusesForeignOrigins(origin: String?) async {
        let response = await respond(origin: origin)
        #expect(response.status == 403)
        #expect(code(response) == "forbidden_origin")
        #expect(response.headers["Access-Control-Allow-Origin"] == nil)
    }

    @Test(arguments: [nil, "", "K", "k ", "wrong"])
    func refusesMissingOrWrongKeys(key: String?) async {
        let response = await respond(key: key)
        #expect(response.status == 403)
        #expect(code(response) == "invalid_invoke_key")
        #expect(response.headers[BinaryIPC.errorHeader] == "invalid_invoke_key")
    }

    @Test func mapsErrorsToStatusCodes() async {
        #expect(await respond("missing").status == 404)
        #expect(code(await respond("json")) == "unknown_command") // JSON commands aren't binary
        let badArguments = await respond("repeat", arguments: "%7B%22factor%22%3A%22x%22%7D")
        #expect(badArguments.status == 400)
        #expect(code(badArguments) == "invalid_arguments")
        let failed = await respond("fail")
        #expect(failed.status == 500)
        #expect(code(failed) == "nope")
        #expect(failed.headers["Access-Control-Allow-Origin"] == "wings://app") // the page can read the error
        #expect(await respond(method: "GET").status == 405)
        #expect(await respond("wings://app/echo").status == 404) // not the IPC host
    }

    @Test func defaultContentSecurityPolicyAllowsTheIPCEndpoint() {
        #expect(ContentSecurityPolicy.default.contains("connect-src 'self' wings://ipc"))
    }
}
