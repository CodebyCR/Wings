#if !os(Windows) // no Ed25519 there yet
import Foundation
import Testing
import WingsUpdateFormat

@Suite("Update feed")
struct UpdateFeedTests {
    let manifest = UpdateManifest(
        app: "dev.example.notes", version: "1.2.0", notes: "Schöner 🪽", packages: ["macos-arm64": .init(url: "a.zip", sha256: "00", size: 1)]
    )

    @Test func opensOnlyWhatTheKeySigned() throws {
        let (key, other) = (try SignedUpdate.makeKey(), try SignedUpdate.makeKey())
        let file = try SignedUpdate.sign(manifest, privateKey: key.privateKey)
        #expect(try SignedUpdate.open(file, publicKey: key.publicKey) == manifest)
        #expect(throws: UpdateFeedError.badSignature) { try SignedUpdate.open(file, publicKey: other.publicKey) }
        #expect(throws: UpdateFeedError.badKey) { try SignedUpdate.open(file, publicKey: "nope") }
        #expect(throws: UpdateFeedError.badKey) { try SignedUpdate.sign(manifest, privateKey: "nope") }
    }

    @Test func aChangedManifestIsRefused() throws {
        let key = try SignedUpdate.makeKey()
        var file = try #require(JSONSerialization.jsonObject(with: SignedUpdate.sign(manifest, privateKey: key.privateKey)) as? [String: String])
        let bytes = try #require(file["manifest"].flatMap { Data(base64Encoded: $0) })
        let newer = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "1.2.0", with: "9.9.9")
        file["manifest"] = Data(newer.utf8).base64EncodedString()
        #expect(throws: UpdateFeedError.badSignature) {
            try SignedUpdate.open(JSONSerialization.data(withJSONObject: file), publicKey: key.publicKey)
        }
        #expect(throws: UpdateFeedError.malformed) { try SignedUpdate.open(Data("<html>".utf8), publicKey: key.publicKey) }
    }

    @Test func versionsInOrder() throws {
        let ordered = ["0.9", "1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta.2", "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0", "1.0.1", "1.2", "1.10", "2"]
        let versions = try ordered.map { try #require(AppVersion($0)) }
        for (index, version) in versions.enumerated() {
            for later in versions[(index + 1)...] { #expect(version < later && !(later < version)) }
        }
        #expect(AppVersion("1.0") == AppVersion("1.0.0+build5"))
        for text in ["", "v1", "1..2", "1.x", "-1", "1.0-"] { #expect(AppVersion(text) == nil, "\(text)") }
    }

    @Test func hashesFiles() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "wings-hash-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("abc".utf8).write(to: file)
        #expect(try SignedUpdate.sha256(of: file) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
#endif
