//
//  MacInstaller.swift
//  WingsUpdater
//
//  Replaces a macOS app bundle: unpack next to it, check everything, swap, start again.
//

#if os(macOS)
import Foundation
import Security
import Wings
import WingsUpdateFormat

struct MacInstaller: Sendable {
    /// The app to replace.
    let bundle: URL

    init(bundle: URL) throws {
        self.bundle = bundle.standardizedFileURL
        guard bundle.pathExtension == "app" else {
            throw CommandError(code: "update_unavailable", message: "Only a bundled app can be updated (wings bundle).")
        }
        // Gatekeeper runs an app that was never moved out of its download folder from a read-only copy.
        guard !bundle.path.contains("/AppTranslocation/"),
              FileManager.default.isWritableFile(atPath: bundle.deletingLastPathComponent().path) else {
            throw CommandError(code: "update_failed", message: "The app can't be replaced where it is; move it to Applications.")
        }
    }

    /// Checks and unpacks `archive`; returns the new app, on the same volume as the old one.
    func prepare(_ archive: URL, package: UpdateManifest.Package, manifest: UpdateManifest) async throws -> URL {
        // Size first: cheap, and the checksum then reads no more than was promised.
        let size = try FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? NSNumber
        guard size?.intValue == package.size, try SignedUpdate.sha256(of: archive) == package.sha256.lowercased() else {
            throw untrusted("the download isn't the package that was signed")
        }
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: bundle, create: true)
        do {
            return try unpack(archive, into: folder, manifest: manifest)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    private func unpack(_ archive: URL, into folder: URL, manifest: UpdateManifest) throws -> URL {
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", archive.path, folder.path]
        ditto.standardError = FileHandle.nullDevice
        try ditto.run()
        ditto.waitUntilExit()
        let apps = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "app" }
        guard ditto.terminationStatus == 0, apps.count == 1, let app = apps.first else {
            throw CommandError(code: "update_failed", message: "The update can't be unpacked.")
        }
        let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == manifest.app,
              info?["CFBundleShortVersionString"] as? String == manifest.version else {
            throw untrusted("the package contains another app or version")
        }
        let team = try Self.team(of: app) // also checks the code signature
        if let own = try? Self.team(of: bundle), own != team {
            throw untrusted("the update is signed by another team")
        }
        return app
    }

    /// The team that signed the app, nil for an ad hoc signature. Throws if the signature isn't valid.
    static func team(of app: URL) throws -> String? {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else {
            throw CommandError(code: "update_untrusted", message: "The app's code signature isn't valid.")
        }
        var info: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Swaps the apps in one step; the old one stays if that fails.
    func replace(with app: URL) throws {
        do {
            _ = try FileManager.default.replaceItemAt(bundle, withItemAt: app, options: .usingNewMetadataOnly)
        } catch {
            throw CommandError(code: "update_failed", message: "The app couldn't be replaced: \(error.localizedDescription)")
        }
        try? FileManager.default.removeItem(at: app.deletingLastPathComponent())
    }

    /// Opens the app once process `pid` has ended (gives up after 30 s).
    func relaunchAfterExit(of pid: Int32) throws {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [
            "-c", #"i=0; while kill -0 "$1" 2>/dev/null; do i=$((i+1)); [ $i -gt 300 ] && exit 1; sleep 0.1; done; exec /usr/bin/open "$2""#,
            "wings-relaunch", String(pid), bundle.path,
        ]
        try helper.run()
    }

    private func untrusted(_ reason: String) -> CommandError {
        CommandError(code: "update_untrusted", message: "The update was refused: \(reason).")
    }
}
#endif
