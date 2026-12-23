//
//  Release.swift
//  WingsCLI
//
//  `wings update-key` and `wings release`: what the updater (WingsUpdater) reads.
//

import Foundation
import WingsUpdateFormat

public enum Release {
    /// Holds the private key where no file should lie around (CI).
    static let keyVariable = "WINGS_UPDATE_KEY"

    public static var defaultKeyFile: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/wings/update-key")
    }

    /// Creates a key file only the user can read and returns the public key. Never replaces one: apps already
    /// shipped accept only updates signed with the key they know.
    @discardableResult
    public static func makeKey(at file: URL = defaultKeyFile) throws -> String {
        guard !FileManager.default.fileExists(atPath: file.path) else {
            throw CLIError("\(file.path) exists already. Apps you shipped accept only updates signed with it, so it isn't replaced.")
        }
        let key = try SignedUpdate.makeKey()
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(
            atPath: file.path, contents: Data("\(key.privateKey)\n".utf8), attributes: [.posixPermissions: 0o600]
        ) else { throw CLIError("couldn't write \(file.path)") }
        return key.publicKey
    }

    static func privateKey(file: URL?, environment: [String: String] = ProcessInfo.processInfo.environment) throws -> String {
        if file == nil, let key = environment[keyVariable], !key.isEmpty { return key }
        let file = file ?? defaultKeyFile
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            throw CLIError("No update key at \(file.path): create one with `wings update-key`, or set \(keyVariable).")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Packs a bundled app: `<Name>-<version>-<platform>.zip` and the signed update.json that points to it.
    @discardableResult
    public static func package(app: URL, notes: String?, privateKey: String, into folder: URL) throws -> UpdateManifest {
        let plist = try Data(contentsOf: app.appending(path: "Contents/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
        guard let identifier = info?["CFBundleIdentifier"] as? String,
              let version = info?["CFBundleShortVersionString"] as? String, AppVersion(version) != nil else {
            throw CLIError("\(app.lastPathComponent) needs an identifier and a version like 1.2.3 (wings.json: bundle).")
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let platform = UpdateManifest.currentPlatform
        let name = app.deletingPathExtension().lastPathComponent.split(whereSeparator: \.isWhitespace).joined(separator: "-")
        let archive = folder.appending(path: "\(name)-\(version)-\(platform).zip")
        try? FileManager.default.removeItem(at: archive)
        let zipped = try run(["ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", app.path, archive.path], in: folder, capture: true)
        guard zipped.status == 0 else { throw CLIError("ditto couldn't pack the app: \(zipped.output)") }
        let size = try FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? NSNumber
        // The name alone: the zip lies next to update.json, wherever that is.
        let url = archive.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? archive.lastPathComponent
        let manifest = UpdateManifest(app: identifier, version: version, notes: notes, packages: [
            platform: .init(url: url, sha256: try SignedUpdate.sha256(of: archive), size: size?.intValue ?? 0)
        ])
        do {
            try SignedUpdate.sign(manifest, privateKey: privateKey).write(to: folder.appending(path: "update.json"))
        } catch UpdateFeedError.badKey {
            throw CLIError("The update key isn't valid; it should be what `wings update-key` wrote.")
        }
        return manifest
    }

    /// `wings release`: bundle, pack, sign.
    public static func release(root: URL, config: ProjectConfig, signIdentity: String?, notes: String?, keyFile: URL?) throws {
        #if os(macOS)
        let key = try privateKey(file: keyFile) // before the long build
        let app = try AppBundler.bundle(root: root, config: config, signIdentity: signIdentity, output: nil)
        let folder = root.appending(path: "dist/release")
        let manifest = try package(app: app, notes: notes, privateKey: key, into: folder)
        print("release \(manifest.version) in \(folder.path): upload both files to the same place")
        #else
        throw CLIError("wings release works on macOS only for now.")
        #endif
    }
}
