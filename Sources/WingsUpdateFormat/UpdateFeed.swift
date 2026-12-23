//
//  UpdateFeed.swift
//  WingsUpdateFormat
//
//  update.json: written by `wings release`, read by `Updater`. One Ed25519 signature covers everything the
//  updater relies on – version, app and the packages' checksums – so whoever controls the server can neither
//  change a package nor offer an old one as new.
//

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#elseif canImport(Crypto)
import Crypto
#endif

/// What a release offers.
public struct UpdateManifest: Codable, Equatable, Sendable {
    public struct Package: Codable, Equatable, Sendable {
        /// Absolute, or relative to update.json.
        public var url: String
        /// Hex.
        public var sha256: String
        public var size: Int

        public init(url: String, sha256: String, size: Int) {
            self.url = url
            self.sha256 = sha256
            self.size = size
        }
    }

    /// The app's identifier: one key may sign several apps.
    public var app: String
    public var version: String
    public var notes: String?
    /// By platform, e.g. `macos-arm64`.
    public var packages: [String: Package]

    public init(app: String, version: String, notes: String?, packages: [String: Package]) {
        self.app = app
        self.version = version
        self.notes = notes
        self.packages = packages
    }

    /// `macos-arm64`, `linux-x86_64` …
    public static var currentPlatform: String {
        #if os(macOS)
        let system = "macos"
        #elseif os(Windows)
        let system = "windows"
        #else
        let system = "linux"
        #endif
        #if arch(arm64)
        return system + "-arm64"
        #else
        return system + "-x86_64"
        #endif
    }
}

public enum UpdateFeedError: Error, Equatable {
    case malformed
    case badSignature
    case badKey
    /// No Ed25519 here yet (Windows).
    case unsupported
}

/// The file itself: the manifest's exact bytes and their signature, both Base64.
public struct SignedUpdate: Codable, Sendable {
    var manifest: Data
    var signature: Data

    /// Keeps these signatures from being valid for anything else the key might sign.
    private static let context = Data("wings-update-1\n".utf8)

    /// `privateKey`: from `makeKey`.
    public static func sign(_ manifest: UpdateManifest, privateKey: String) throws -> Data {
        #if canImport(CryptoKit) || canImport(Crypto)
        guard let raw = Data(base64Encoded: privateKey), let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
            throw UpdateFeedError.badKey
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bytes = try encoder.encode(manifest)
        let signed = SignedUpdate(manifest: bytes, signature: try key.signature(for: context + bytes))
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(signed)
        #else
        throw UpdateFeedError.unsupported
        #endif
    }

    /// The manifest in `file`, if `publicKey` signed it.
    public static func open(_ file: Data, publicKey: String) throws -> UpdateManifest {
        #if canImport(CryptoKit) || canImport(Crypto)
        guard let raw = Data(base64Encoded: publicKey), let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else {
            throw UpdateFeedError.badKey
        }
        guard let signed = try? JSONDecoder().decode(SignedUpdate.self, from: file) else { throw UpdateFeedError.malformed }
        guard key.isValidSignature(signed.signature, for: context + signed.manifest) else { throw UpdateFeedError.badSignature }
        guard let manifest = try? JSONDecoder().decode(UpdateManifest.self, from: signed.manifest) else { throw UpdateFeedError.malformed }
        return manifest
        #else
        throw UpdateFeedError.unsupported
        #endif
    }

    /// A new key pair, Base64.
    public static func makeKey() throws -> (privateKey: String, publicKey: String) {
        #if canImport(CryptoKit) || canImport(Crypto)
        let key = Curve25519.Signing.PrivateKey()
        return (key.rawRepresentation.base64EncodedString(), key.publicKey.rawRepresentation.base64EncodedString())
        #else
        throw UpdateFeedError.unsupported
        #endif
    }

    /// SHA-256 of a file, hex, read in pieces.
    public static func sha256(of file: URL) throws -> String {
        #if canImport(CryptoKit) || canImport(Crypto)
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
        #else
        throw UpdateFeedError.unsupported
        #endif
    }
}

/// `1.2.3` or `1.2.3-beta.1`, ordered like Semantic Versioning; missing parts count as 0.
public struct AppVersion: Comparable, Sendable {
    private let numbers: [Int]
    private let prerelease: [String]

    public init?(_ text: String) {
        let main = text.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)[0] // build metadata doesn't count
        let parts = main.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = parts[0].split(separator: ".", omittingEmptySubsequences: false).map { part in
            part.allSatisfy { ("0"..."9").contains($0) } ? Int(part) : nil
        }
        guard numbers.allSatisfy({ $0 != nil }) else { return nil }
        self.numbers = numbers.compactMap { $0 }
        prerelease = parts.count > 1 ? parts[1].split(separator: ".").map(String.init) : []
        if parts.count > 1, prerelease.isEmpty { return nil }
    }

    public static func == (lhs: AppVersion, rhs: AppVersion) -> Bool { !(lhs < rhs) && !(rhs < lhs) }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        for index in 0..<max(lhs.numbers.count, rhs.numbers.count) {
            let (a, b) = (index < lhs.numbers.count ? lhs.numbers[index] : 0, index < rhs.numbers.count ? rhs.numbers[index] : 0)
            if a != b { return a < b }
        }
        // A pre-release comes before its release.
        if lhs.prerelease.isEmpty || rhs.prerelease.isEmpty { return !lhs.prerelease.isEmpty && rhs.prerelease.isEmpty }
        for (a, b) in zip(lhs.prerelease, rhs.prerelease) where a != b {
            switch (Int(a), Int(b)) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a < b
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}
