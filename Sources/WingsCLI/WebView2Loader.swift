//
//  WebView2Loader.swift
//  WingsCLI
//
//  Windows: a Wings app loads WebView2Loader.dll from next to its executable. `wings dev`, `wings build`
//  and `wings bundle` put it there: from the NuGet package of the WebView2 SDK (the same version as the
//  headers in Sources/CWingsWebView2/vendor), checked against its SHA-256 and cached per user.
//

import Foundation

enum WebView2Loader {
    static let version = "1.0.4402.50"
    static let packageSHA256 = "ce932a5fc2e49a050839434eec3d31f8ff0b7cb8e2ffcc79cb541b256f4b1f2b"
    static let fileName = "WebView2Loader.dll"
    static var packageURL: String {
        "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/\(version)/microsoft.web.webview2.\(version).nupkg"
    }

    /// "x64" or "arm64", as the folders in the package are named.
    static func architecture(_ environment: [String: String]) -> String {
        let value = environment.first { $0.key.caseInsensitiveCompare("PROCESSOR_ARCHITECTURE") == .orderedSame }?.value
        return value?.uppercased() == "ARM64" ? "arm64" : "x64"
    }

    /// Copies the loader into `folder` (on Windows; elsewhere nothing to do). Returns its URL.
    @discardableResult
    static func install(into folder: URL) throws -> URL? {
        guard HostSystem.isWindows else { return nil }
        let target = folder.appending(path: fileName)
        if FileManager.default.fileExists(atPath: target.path) { return target }
        let cached = try cachedLoader()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: cached, to: target)
        return target
    }

    /// %LOCALAPPDATA%\Wings\webview2-<version>\<arch>\WebView2Loader.dll, downloaded once.
    private static func cachedLoader() throws -> URL {
        let environment = ProcessInfo.processInfo.environment
        let arch = architecture(environment)
        let base = environment["LOCALAPPDATA"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
        let folder = base.appending(path: "Wings/webview2-\(version)/\(arch)")
        let dll = folder.appending(path: fileName)
        if FileManager.default.fileExists(atPath: dll.path) { return dll }

        print("fetching \(fileName) (WebView2 SDK \(version), \(arch)) …")
        let temp = FileManager.default.temporaryDirectory.appending(path: "wings-webview2-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let package = temp.appending(path: "webview2.nupkg")
        // Windows' own curl and tar (bsdtar reads zip), not ones from Git for Windows that may come first in PATH.
        let system32 = (environment["SystemRoot"] ?? "C:\\Windows") + "\\System32\\"
        let fetched = try run([system32 + "curl.exe", "-sSfL", "-o", HostSystem.nativePath(package), packageURL], in: temp, capture: true)
        guard fetched.status == 0 else { throw CLIError("couldn't download the WebView2 SDK (\(packageURL)): \(fetched.output)") }
        let digest = SHA256.hex(of: try Data(contentsOf: package))
        guard digest == packageSHA256 else { throw CLIError("WebView2 SDK checksum mismatch: \(digest)") }
        let member = "build/native/\(arch)/\(fileName)"
        let extracted = try run([system32 + "tar.exe", "-xf", HostSystem.nativePath(package), member], in: temp, capture: true)
        guard extracted.status == 0 else { throw CLIError("couldn't unpack \(member): \(extracted.output)") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: dll)
        try FileManager.default.moveItem(at: temp.appending(path: member), to: dll)
        return dll
    }
}

/// SHA-256 (FIPS 180-4) for checking downloads: CryptoKit doesn't exist on Windows and Linux, and one
/// checksum isn't worth a dependency.
enum SHA256 {
    static func hex(of data: Data) -> String {
        digest(of: data).map { String(format: "%02x", $0) }.joined()
    }

    static func digest(of data: Data) -> [UInt8] {
        var hash: [UInt32] = [
            0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
        ]
        var message = [UInt8](data)
        let bitLength = UInt64(message.count) * 8
        message.append(0x80)
        while message.count % 64 != 56 { message.append(0) }
        for shift in stride(from: 56, through: 0, by: -8) { message.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(shift))) }

        var w = [UInt32](repeating: 0, count: 64)
        for chunk in stride(from: 0, to: message.count, by: 64) {
            for i in 0..<16 {
                let j = chunk + i * 4
                w[i] = UInt32(message[j]) << 24 | UInt32(message[j + 1]) << 16 | UInt32(message[j + 2]) << 8 | UInt32(message[j + 3])
            }
            for i in 16..<64 {
                let s0 = rotate(w[i - 15], 7) ^ rotate(w[i - 15], 18) ^ (w[i - 15] >> 3)
                let s1 = rotate(w[i - 2], 17) ^ rotate(w[i - 2], 19) ^ (w[i - 2] >> 10)
                w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
            }
            var (a, b, c, d, e, f, g, h) = (hash[0], hash[1], hash[2], hash[3], hash[4], hash[5], hash[6], hash[7])
            for i in 0..<64 {
                let s1 = rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25)
                let choice = (e & f) ^ (~e & g)
                let t1 = h &+ s1 &+ choice &+ k[i] &+ w[i]
                let s0 = rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22)
                let majority = (a & b) ^ (a & c) ^ (b & c)
                let t2 = s0 &+ majority
                (h, g, f, e, d, c, b, a) = (g, f, e, d &+ t1, c, b, a, t1 &+ t2)
            }
            for (i, value) in [a, b, c, d, e, f, g, h].enumerated() { hash[i] = hash[i] &+ value }
        }
        return hash.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> UInt32(24 - $0 * 8)) } }
    }

    private static func rotate(_ value: UInt32, _ count: UInt32) -> UInt32 {
        (value >> count) | (value << (32 - count))
    }

    private static let k: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]
}
