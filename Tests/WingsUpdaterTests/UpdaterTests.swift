#if !os(Windows)
import Foundation
import Testing
import Wings
import WingsUpdateFormat
@testable import WingsCLI
@testable import WingsUpdater

/// Checking for updates against a feed in a folder.
@MainActor
@Suite("Updater")
struct UpdaterTests {
    let folder: URL
    let key: (privateKey: String, publicKey: String)

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wings-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        key = try SignedUpdate.makeKey()
    }

    func publish(_ version: String, app: String = "dev.example.a") throws {
        let manifest = UpdateManifest(app: app, version: version, notes: "News", packages: [:])
        try SignedUpdate.sign(manifest, privateKey: key.privateKey).write(to: folder.appending(path: "update.json"))
    }

    func updater(_ version: String?, publicKey: String? = nil) -> Updater {
        Updater(feed: folder.appending(path: "update.json"), publicKey: publicKey ?? key.publicKey, currentVersion: version, identifier: "dev.example.a")
    }

    func code(_ body: () async throws -> Void) async -> String? {
        do { try await body() } catch { return (error as? CommandError)?.code ?? "\(error)" }
        return nil
    }

    @Test func findsOnlyNewerVersions() async throws {
        try publish("1.1.0")
        #expect(try await updater("1.0.9").check() == .init(version: "1.1.0", notes: "News", canInstall: false)) // no package for us
        #expect(try await updater("1.1.0").check() == nil)
        #expect(try await updater("2.0.0").check() == nil)
    }

    @Test func pagesReachAnUpdaterNobodyElseKeeps() async throws {
        try publish("1.1.0")
        let app = WingsApp(frontend: folder, options: WindowOptions(title: "Test"))
        app.install(updater("1.0.0"))
        let reply = try await app.commands.invoke("update.check", arguments: Data())
        #expect(try JSONDecoder().decode(Updater.Release?.self, from: reply)?.version == "1.1.0")
    }

    @Test func refusesForeignFeeds() async throws {
        #expect(await code { _ = try await updater("1.0.0").check() } == "update_failed") // nothing published
        try publish("1.1.0", app: "dev.example.b")
        #expect(await code { _ = try await updater("1.0.0").check() } == "update_untrusted")
        try publish("1.1.0")
        let other = try SignedUpdate.makeKey().publicKey
        #expect(await code { _ = try await updater("1.0.0", publicKey: other).check() } == "update_untrusted")
        #expect(await code { try await updater("1.0.0").download() } == "update_unavailable") // check first
    }

    @Test func needsHTTPSOnTheNetwork() {
        for url in ["https://example.com/u.json", "http://localhost:8000/u.json", "file:///tmp/u.json"] {
            #expect(Updater.isAcceptable(URL(string: url)!))
        }
        for url in ["http://example.com/u.json", "ftp://example.com/u", "http://localhost.evil.com/u"] {
            #expect(!Updater.isAcceptable(URL(string: url)!))
        }
    }

    @Test func theKeyFileIsPrivateAndNeverReplaced() throws {
        let file = folder.appending(path: "keys/update-key")
        let publicKey = try Release.makeKey(at: file)
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600)
        #expect(throws: CLIError.self) { try Release.makeKey(at: file) }
        let secret = try Release.privateKey(file: file, environment: ["WINGS_UPDATE_KEY": "ignored"])
        let signed = try SignedUpdate.sign(.init(app: "a", version: "1", notes: nil, packages: [:]), privateKey: secret)
        #expect(try SignedUpdate.open(signed, publicKey: publicKey).version == "1")
        #expect(try Release.privateKey(file: nil, environment: ["WINGS_UPDATE_KEY": "abc"]) == "abc")
    }
}

#if os(macOS)
/// Packing with `wings release` and replacing real (tiny, ad hoc signed) app bundles.
@Suite("Installing on macOS")
struct MacInstallerTests {
    let folder: URL
    let key: (privateKey: String, publicKey: String)

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wings-install-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        key = try SignedUpdate.makeKey()
    }

    @discardableResult
    func makeApp(_ place: String, version: String, id: String = "dev.example.a", signed: Bool = true) throws -> URL {
        let app = folder.appending(path: "\(place)/My App.app")
        try FileManager.default.createDirectory(at: app.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        let info = AppBundler.infoPlist(app: "a", settings: .init(identifier: id, version: version), hasIcon: false)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: app.appending(path: "Contents/MacOS/a").path)
        if signed { try AppBundler.sign(app: app, identity: "-") }
        return app
    }

    func version(of app: URL) -> String? {
        NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }

    func pack(_ app: URL) throws -> (archive: URL, manifest: UpdateManifest, package: UpdateManifest.Package) {
        let release = folder.appending(path: "release")
        let manifest = try Release.package(app: app, notes: nil, privateKey: key.privateKey, into: release)
        let package = try #require(manifest.packages[UpdateManifest.currentPlatform])
        return (release.appending(path: try #require(package.url.removingPercentEncoding)), manifest, package)
    }

    @Test func replacesTheAppWithTheNewOne() async throws {
        let installed = try makeApp("installed", version: "1.0.0")
        let (archive, manifest, package) = try pack(makeApp("new", version: "1.1.0"))
        #expect(package.url == "My-App-1.1.0-\(UpdateManifest.currentPlatform).zip")
        let feed = try Data(contentsOf: folder.appending(path: "release/update.json"))
        #expect(try SignedUpdate.open(feed, publicKey: key.publicKey) == manifest)

        let installer = try MacInstaller(bundle: installed)
        let staged = try await installer.prepare(archive, package: package, manifest: manifest)
        #expect(version(of: installed) == "1.0.0") // untouched so far
        try installer.replace(with: staged)
        #expect(version(of: installed) == "1.1.0")
        #expect(try MacInstaller.team(of: installed) == nil) // signature still valid, ad hoc
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appending(path: "installed").path) == ["My App.app"])
    }

    @Test func refusesWhatWasNotSigned() async throws {
        let installer = try MacInstaller(bundle: makeApp("installed", version: "1.0.0"))
        func refused(_ archive: URL, _ package: UpdateManifest.Package, _ manifest: UpdateManifest) async -> Bool {
            do { _ = try await installer.prepare(archive, package: package, manifest: manifest) } catch {
                return (error as? CommandError)?.code == "update_untrusted"
            }
            return false
        }
        let (archive, manifest, package) = try pack(makeApp("new", version: "1.1.0"))
        var other = package
        other.sha256 = String(repeating: "0", count: 64)
        #expect(await refused(archive, other, manifest))
        other = package
        other.size += 1
        #expect(await refused(archive, other, manifest))
        var wrong = manifest
        wrong.version = "1.2.0"
        #expect(await refused(archive, package, wrong))
        wrong = manifest
        wrong.app = "dev.example.b"
        #expect(await refused(archive, package, wrong))

        // A package whose code signature is broken.
        let broken = try makeApp("broken", version: "1.1.0")
        try FileManager.default.createDirectory(at: broken.appending(path: "Contents/Resources"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: broken.appending(path: "Contents/Resources/added.txt"))
        let brokenPack = try pack(broken)
        #expect(await refused(brokenPack.archive, brokenPack.package, brokenPack.manifest))
        #expect(version(of: installer.bundle) == "1.0.0")
    }

    @Test func onlyBundledApps() {
        #expect(throws: CommandError.self) { try MacInstaller(bundle: folder) }
        #expect(throws: CommandError.self) { try MacInstaller(bundle: URL(fileURLWithPath: "/private/var/x/AppTranslocation/1/d/A.app")) }
    }
}
#endif
#endif
