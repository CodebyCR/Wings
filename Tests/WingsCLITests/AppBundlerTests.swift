import Foundation
import Testing
@testable import WingsCLI

@Suite("wings bundle")
struct AppBundlerTests {
    @Test func infoPlistDefaults() {
        let info = AppBundler.infoPlist(app: "Notes", settings: .init(), hasIcon: false)
        #expect(info["CFBundleExecutable"] as? String == "Notes")
        #expect(info["CFBundleIdentifier"] as? String == "com.example.notes")
        #expect(info["CFBundlePackageType"] as? String == "APPL")
        #expect(info["CFBundleShortVersionString"] as? String == "0.1.0")
        #expect(info["CFBundleVersion"] as? String == "1")
        #expect(info["LSMinimumSystemVersion"] as? String == "15.0")
        #expect(info["NSPrincipalClass"] as? String == "NSApplication")
        #expect(info["CFBundleIconFile"] == nil)
    }

    @Test func infoPlistUsesTheSettings() {
        let settings = ProjectConfig.BundleSettings(
            identifier: "dev.example.notes", displayName: "My Notes", version: "1.2.3", build: "42",
            minimumSystemVersion: "26.0", extraInfo: ["NSHumanReadableCopyright": "© Me", "CFBundleVersion": "43"]
        )
        let info = AppBundler.infoPlist(app: "Notes", settings: settings, hasIcon: true)
        #expect(info["CFBundleIdentifier"] as? String == "dev.example.notes")
        #expect(info["CFBundleName"] as? String == "My Notes")
        #expect(info["CFBundleExecutable"] as? String == "Notes") // the binary keeps the target name
        #expect(info["CFBundleShortVersionString"] as? String == "1.2.3")
        #expect(info["CFBundleVersion"] as? String == "43") // extraInfo wins
        #expect(info["LSMinimumSystemVersion"] as? String == "26.0")
        #expect(info["CFBundleIconFile"] as? String == "AppIcon")
        #expect(info["NSHumanReadableCopyright"] as? String == "© Me")
        // Serializable as a property list.
        #expect((try? PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)) != nil)
    }

    @Test func iconsetHasAllMacSizes() {
        #expect(AppBundler.iconSizes.count == 10)
        #expect(AppBundler.iconSizes.contains { $0 == ("icon_512x512@2x.png", 1024) })
        #expect(AppBundler.iconSizes.contains { $0 == ("icon_16x16.png", 16) })
    }

    /// Needs `sips` and `iconutil` (macOS only, like `wings bundle` for now).
    @Test(.enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/iconutil")))
    func pngBecomesAnIcns() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wings-icon-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = folder.appending(path: "icon.png")
        let system = "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericApplicationIcon.icns"
        try #require(FileManager.default.fileExists(atPath: system))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
        process.arguments = ["-s", "format", "png", "-z", "1024", "1024", system, "--out", png.path]
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()

        let icns = folder.appending(path: "AppIcon.icns")
        try AppBundler.makeIcon(from: png, into: icns)
        let header = try Data(contentsOf: icns).prefix(4)
        #expect(String(decoding: header, as: UTF8.self) == "icns")
        #expect(throws: CLIError.self) { try AppBundler.makeIcon(from: folder.appending(path: "icon.gif"), into: icns) }
    }

    @Test func newProjectsShowTheBundleSettings() throws {
        let config = NewProject.config(name: "NoteTaker")
        #expect(config.bundle == .init(identifier: "com.example.notetaker", version: "0.1.0"))
        let data = try JSONEncoder().encode(config)
        #expect(try JSONDecoder().decode(ProjectConfig.self, from: data) == config)
        // Older wings.json files without "bundle" still load.
        let old = #"{"app":"A","shared":"Sources/AShared","frontend":{"kind":"js","path":"Sources/A/Frontend"},"types":"x.d.ts"}"#
        #expect(try JSONDecoder().decode(ProjectConfig.self, from: Data(old.utf8)).bundle == nil)
    }
}
