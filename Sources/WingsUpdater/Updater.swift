//
//  Updater.swift
//  WingsUpdater
//
//  Updates for apps outside of an app store: reads a signed update.json (`wings release` writes it), and on
//  macOS downloads the new app, checks it, replaces this one and starts it again.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Wings
import WingsUpdateFormat

/// Commands for pages: `update.check`, `update.download`, `update.install`.
///
///     let updater = Updater(feed: URL(string: "https://example.com/update.json")!, publicKey: "…")
///     app.install(updater)
///     // page: const update = await wings.invoke("update.check");   // { version, notes, canInstall } or null
///
/// Checks on macOS and Linux; installs on macOS. Errors: `update_unavailable` (not a bundled app, or no package
/// for this platform), `update_untrusted` (signature, checksum or app don't match), `update_failed`.
@MainActor
public final class Updater: WingsPlugin {
    public struct Release: Codable, Sendable, Equatable {
        public var version: String
        public var notes: String?
        /// Whether `download` and `install` work here; else point the user to your download page.
        public var canInstall: Bool
    }

    private let feed: URL
    private let publicKey: String
    private let currentVersion: String?
    private let identifier: String?
    private weak var app: WingsApp?
    /// The last release found, and its app once downloaded and checked.
    private var found: UpdateManifest?
    private var staged: (version: String, app: URL)?

    /// - Parameters:
    ///   - feed: update.json, over HTTPS. For GitHub releases: `https://github.com/<you>/<app>/releases/latest/download/update.json`.
    ///   - publicKey: what `wings update-key` printed.
    ///   - currentVersion: defaults to the bundle's version. Linux apps have none and must pass it.
    ///   - identifier: `bundle.identifier` in wings.json; defaults to the bundle's.
    public init(feed: URL, publicKey: String, currentVersion: String? = nil, identifier: String? = nil) {
        precondition(Self.isAcceptable(feed), "The update feed must be an https URL: \(feed)")
        self.feed = feed
        self.publicKey = publicKey
        self.currentVersion = currentVersion ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        self.identifier = identifier ?? Bundle.main.bundleIdentifier
    }

    public func install(in app: WingsApp) {
        self.app = app
        // The commands keep the updater alive: `app.install(Updater(…))` is its only other owner.
        app.commands.register("update.check") { @MainActor () async throws -> Release? in try await self.check() }
        app.commands.register("update.download") { @MainActor () async throws -> NoOutput in
            try await self.download()
            return NoOutput()
        }
        app.commands.register("update.install") { @MainActor () throws -> NoOutput in
            try self.installAndRelaunch()
            return NoOutput()
        }
    }

    /// The newer release, or nil if this is the newest.
    public func check() async throws -> Release? {
        guard let identifier, let current = currentVersion.flatMap(AppVersion.init) else {
            throw CommandError(code: "update_unavailable", message: "This app has no version or identifier to update (is it bundled?).")
        }
        let file = try await Self.fetch(feed)
        let manifest: UpdateManifest
        do {
            manifest = try SignedUpdate.open(file, publicKey: publicKey)
        } catch UpdateFeedError.unsupported {
            throw CommandError(code: "update_unavailable", message: "Updates aren't supported on this platform yet.")
        } catch {
            throw CommandError(code: "update_untrusted", message: "The update feed isn't signed with this app's key.")
        }
        guard manifest.app == identifier, let version = AppVersion(manifest.version) else {
            throw CommandError(code: "update_untrusted", message: "The update feed belongs to another app.")
        }
        guard version > current else {
            found = nil
            return nil
        }
        found = manifest
        return Release(version: manifest.version, notes: manifest.notes, canInstall: Self.installsHere && package(of: manifest) != nil)
    }

    /// Downloads and checks the release `check` found. The running app stays as it is.
    public func download() async throws {
        #if os(macOS)
        guard let manifest = found, let package = package(of: manifest) else {
            throw CommandError(code: "update_unavailable", message: "There is no update to download; call check first.")
        }
        if staged?.version == manifest.version { return }
        guard let url = URL(string: package.url, relativeTo: feed)?.absoluteURL, Self.isAcceptable(url) else {
            throw CommandError(code: "update_failed", message: "The update has no usable address.")
        }
        let installer = try MacInstaller(bundle: Bundle.main.bundleURL)
        let archive = try await Self.downloadFile(url)
        defer { try? FileManager.default.removeItem(at: archive) }
        staged = (manifest.version, try await installer.prepare(archive, package: package, manifest: manifest))
        #else
        throw CommandError(code: "update_unavailable", message: "Updates can't be installed on this platform yet.")
        #endif
    }

    /// Replaces the app with the downloaded one, quits and starts it again. Save the user's work first.
    public func installAndRelaunch() throws {
        #if os(macOS)
        guard let staged else {
            throw CommandError(code: "update_unavailable", message: "There is no downloaded update; call download first.")
        }
        let installer = try MacInstaller(bundle: Bundle.main.bundleURL)
        try installer.replace(with: staged.app)
        self.staged = nil
        try installer.relaunchAfterExit(of: ProcessInfo.processInfo.processIdentifier)
        // Let the page's call get its answer.
        Task { [app] in
            try? await Task.sleep(for: .milliseconds(100))
            if let app { app.quit() } else { exit(0) }
        }
        #else
        throw CommandError(code: "update_unavailable", message: "Updates can't be installed on this platform yet.")
        #endif
    }

    // MARK: Details

    private static var installsHere: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    private func package(of manifest: UpdateManifest) -> UpdateManifest.Package? {
        manifest.packages[UpdateManifest.currentPlatform]
    }

    /// The signature protects the update itself; HTTPS keeps others from seeing or withholding it. Files and
    /// this machine are for trying it out.
    static func isAcceptable(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "https", "file": true
        case "http": ["localhost", "127.0.0.1"].contains(url.host() ?? "")
        default: false
        }
    }

    private nonisolated static func fetch(_ url: URL) async throws -> Data {
        do {
            if url.isFileURL { return try Data(contentsOf: url) } // URLSession on Linux can't
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            let (data, response) = try await URLSession.shared.data(for: request)
            try checkStatus(response)
            return data
        } catch let error as CommandError {
            throw error
        } catch {
            throw CommandError(code: "update_failed", message: "The update feed can't be reached: \(error.localizedDescription)")
        }
    }

    private nonisolated static func checkStatus(_ response: URLResponse) throws {
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw CommandError(code: "update_failed", message: "The update server answered \(status).")
        }
    }

    #if os(macOS)
    private nonisolated static func downloadFile(_ url: URL) async throws -> URL {
        do {
            let (file, response) = try await URLSession.shared.download(from: url)
            try checkStatus(response)
            return file
        } catch let error as CommandError {
            throw error
        } catch {
            throw CommandError(code: "update_failed", message: "The download failed: \(error.localizedDescription)")
        }
    }
    #endif
}
