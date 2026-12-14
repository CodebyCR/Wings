//
//  Bundle.swift
//  WingsCLI
//
//  `wings bundle`: turns the release build into a signed macOS app (#14):
//  dist/<Name>.app/Contents/{MacOS/<Name>, Resources/<SwiftPM resource bundles>, Info.plist}.
//  SwiftPM's resource accessor looks in Bundle.main.resourceURL first, so the frontend and Wings' own
//  resources are found inside the app without changes. Notarization comes later.
//

import Foundation

extension ProjectConfig {
    /// The `bundle` section of wings.json; every field is optional.
    public struct BundleSettings: Codable, Equatable, Sendable {
        /// Reverse-DNS id, e.g. dev.example.notes. Defaults to com.example.<name> (with a warning).
        public var identifier: String?
        /// Shown in the Finder and the menu bar; defaults to the app name.
        public var displayName: String?
        /// CFBundleShortVersionString, default 0.1.0.
        public var version: String?
        /// CFBundleVersion, default 1.
        public var build: String?
        /// Path to a .icns, or a square .png (1024 × 1024 recommended) that is turned into one.
        public var icon: String?
        /// Default macOS 15.0 (what Wings needs).
        public var minimumSystemVersion: String?
        /// codesign identity; "-" (default) signs ad hoc. A real identity adds the hardened runtime.
        public var signIdentity: String?
        /// Extra Info.plist keys (strings), e.g. NSHumanReadableCopyright.
        public var extraInfo: [String: String]?

        public init(
            identifier: String? = nil, displayName: String? = nil, version: String? = nil, build: String? = nil,
            icon: String? = nil, minimumSystemVersion: String? = nil, signIdentity: String? = nil,
            extraInfo: [String: String]? = nil
        ) {
            self.identifier = identifier
            self.displayName = displayName
            self.version = version
            self.build = build
            self.icon = icon
            self.minimumSystemVersion = minimumSystemVersion
            self.signIdentity = signIdentity
            self.extraInfo = extraInfo
        }
    }
}

public enum AppBundler {
    /// The Info.plist of the app.
    public static func infoPlist(app: String, settings: ProjectConfig.BundleSettings, hasIcon: Bool) -> [String: Any] {
        var info: [String: Any] = [
            "CFBundleDevelopmentRegion": "en",
            "CFBundleExecutable": app,
            "CFBundleIdentifier": settings.identifier ?? defaultIdentifier(app),
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleName": settings.displayName ?? app,
            "CFBundleDisplayName": settings.displayName ?? app,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": settings.version ?? "0.1.0",
            "CFBundleVersion": settings.build ?? "1",
            "LSMinimumSystemVersion": settings.minimumSystemVersion ?? "15.0",
            "LSApplicationCategoryType": "public.app-category.developer-tools",
            "NSHighResolutionCapable": true,
            "NSPrincipalClass": "NSApplication",
            "NSSupportsAutomaticGraphicsSwitching": true,
        ]
        if hasIcon { info["CFBundleIconFile"] = "AppIcon" }
        for (key, value) in settings.extraInfo ?? [:] { info[key] = value }
        return info
    }

    static func defaultIdentifier(_ app: String) -> String {
        "com.example.\(app.lowercased())"
    }

    /// Sizes of a macOS iconset: (file name, pixels).
    static let iconSizes: [(String, Int)] = [16, 32, 128, 256, 512].flatMap { size in
        [("icon_\(size)x\(size).png", size), ("icon_\(size)x\(size)@2x.png", size * 2)]
    }

    /// Builds dist/<Name>.app (or `output`) and returns its URL.
    @discardableResult
    public static func bundle(root: URL, config: ProjectConfig, signIdentity: String?, output: URL?) throws -> URL {
        let settings = config.bundle ?? .init()
        if settings.identifier == nil {
            print("warning: no bundle.identifier in wings.json; using \(defaultIdentifier(config.app))")
        }
        try Commands.build(root: root, config: config)
        let bin = URL(fileURLWithPath: try run(["swift", "build", "-c", "release", "--show-bin-path"], in: root, capture: true)
            .output.trimmingCharacters(in: .whitespacesAndNewlines))

        let dist = output ?? root.appending(path: "dist")
        let app = dist.appending(path: "\(settings.displayName ?? config.app).app")
        let contents = app.appending(path: "Contents")
        let manager = FileManager.default
        try? manager.removeItem(at: app)
        try manager.createDirectory(at: contents.appending(path: "MacOS"), withIntermediateDirectories: true)
        try manager.createDirectory(at: contents.appending(path: "Resources"), withIntermediateDirectories: true)

        try manager.copyItem(at: bin.appending(path: config.app), to: contents.appending(path: "MacOS/\(config.app)"))
        // Every SwiftPM resource bundle of the build: the app's frontend and Wings' own scripts.
        for name in try manager.contentsOfDirectory(atPath: bin.path) where name.hasSuffix(".bundle") {
            try manager.copyItem(at: bin.appending(path: name), to: contents.appending(path: "Resources/\(name)"))
        }

        var hasIcon = false
        if let icon = settings.icon {
            try makeIcon(from: root.appending(path: icon), into: contents.appending(path: "Resources/AppIcon.icns"))
            hasIcon = true
        }
        let plist = try PropertyListSerialization.data(
            fromPropertyList: infoPlist(app: config.app, settings: settings, hasIcon: hasIcon), format: .xml, options: 0
        )
        try plist.write(to: contents.appending(path: "Info.plist"))
        try Data("APPL????".utf8).write(to: contents.appending(path: "PkgInfo"))

        try sign(app: app, identity: signIdentity ?? settings.signIdentity ?? "-")
        let size = (manager.enumerator(at: app, includingPropertiesForKeys: [.fileSizeKey])?.compactMap {
            (try? ($0 as? URL)?.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }.reduce(0, +)) ?? 0
        print("bundled \(app.path) (\(size / 1024) KB)")
        return app
    }

    /// .icns copied as is; a .png becomes an iconset (sips) and then an .icns (iconutil).
    static func makeIcon(from source: URL, into destination: URL) throws {
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw CLIError("bundle.icon: \(source.path) not found")
        }
        switch source.pathExtension.lowercased() {
        case "icns":
            try FileManager.default.copyItem(at: source, to: destination)
        case "png":
            let iconset = FileManager.default.temporaryDirectory.appending(path: "wings-\(UUID().uuidString).iconset")
            try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: iconset) }
            for (name, pixels) in iconSizes {
                let result = try run(["sips", "-z", "\(pixels)", "\(pixels)", source.path, "--out", iconset.appending(path: name).path],
                                     in: iconset, capture: true)
                guard result.status == 0 else { throw CLIError("sips couldn't scale the icon: \(result.output)") }
            }
            let result = try run(["iconutil", "-c", "icns", iconset.path, "-o", destination.path], in: iconset, capture: true)
            guard result.status == 0 else { throw CLIError("iconutil failed: \(result.output)") }
        default:
            throw CLIError("bundle.icon must be a .icns or .png")
        }
    }

    /// Ad hoc ("-") or with an identity (then with the hardened runtime and a secure timestamp, as
    /// notarization will need). Verified afterwards.
    static func sign(app: URL, identity: String) throws {
        var arguments = ["codesign", "--force", "--deep", "--sign", identity]
        if identity != "-" { arguments += ["--options", "runtime", "--timestamp"] }
        let signed = try run(arguments + [app.path], in: app.deletingLastPathComponent(), capture: true)
        guard signed.status == 0 else { throw CLIError("codesign failed: \(signed.output)") }
        let verified = try run(["codesign", "--verify", "--deep", "--strict", app.path], in: app.deletingLastPathComponent(), capture: true)
        guard verified.status == 0 else { throw CLIError("the signature doesn't verify: \(verified.output)") }
        print(identity == "-" ? "signed ad hoc (runs on this Mac; for others sign with a Developer ID: --sign \"Developer ID Application: …\")"
                              : "signed with \(identity) (hardened runtime)")
    }
}
