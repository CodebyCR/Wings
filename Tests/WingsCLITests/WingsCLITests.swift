import Foundation
import Testing
@testable import WingsCLI

/// Serialized: one test starts a program, which on Windows can inherit files the others are writing.
@Suite("wings CLI", .serialized)
struct WingsCLITests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wings-cli-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    @Test(arguments: ["Notes", "NoteTaker2", "A"])
    func acceptsTypeNames(name: String) throws {
        try NewProject.validate(name)
    }

    @Test(arguments: ["", "notes", "Note Taker", "2Notes", "Note-Taker", "Nötes", "Note_Taker"])
    func rejectsOtherNames(name: String) {
        #expect(throws: CLIError.self) { try NewProject.validate(name) }
    }

    @Test func templateFillsEveryPlaceholder() throws {
        for wings in [WingsDependency.github, .path("/Users/x/code/WingsCheckout")] {
            let files = try NewProject.files(name: "Notes", template: "js", wings: wings)
            for (path, contents) in files {
                #expect(!path.contains("{{") && !contents.contains("{{Name}}") && !contents.contains("{{Wings"), "\(path)")
            }
            #expect(files["Sources/Notes/main.swift"]?.contains("NotesAPICommands.register(NotesService(), on: app.commands)") == true)
            #expect(files["Sources/NotesShared/NotesAPI.swift"]?.contains("public protocol NotesAPI: Sendable") == true)
        }
        let github = try NewProject.files(name: "Notes", template: "js", wings: .github)["Package.swift"]!
        #expect(github.contains(#".package(url: "https://github.com/CodebyCR/Wings", .upToNextMinor(from: "\#(WingsVersion.current)"))"#))
        #expect(github.contains(#".product(name: "Wings", package: "Wings")"#))
        let local = try NewProject.files(name: "Notes", template: "js", wings: .path("/Users/x/code/WingsCheckout"))["Package.swift"]!
        #expect(local.contains(#".package(path: "/Users/x/code/WingsCheckout")"#))
        #expect(local.contains(#".product(name: "Wings", package: "WingsCheckout")"#)) // identity = folder name
    }

    /// The changelog names the release that new projects ask for.
    @Test func changelogHasTheCurrentVersion() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let changelog = try String(contentsOf: root.appending(path: "CHANGELOG.md"), encoding: .utf8)
        #expect(changelog.contains("\n## \(WingsVersion.current)"))
    }

    @Test func swiftTemplateHasAFrontendPackageAndNoMocks() throws {
        let files = try NewProject.files(name: "Notes", template: "swift", wings: .github)
        for (path, contents) in files {
            #expect(!path.contains("{{") && !contents.contains("{{"), "\(path)")
        }
        #expect(files[".swift-version"] == WasmFrontend.swiftVersion + "\n")
        let frontend = try #require(files["Frontend/Package.swift"])
        #expect(frontend.contains(#".product(name: "WingsClient", package: "Wings")"#))
        #expect(frontend.contains(#".product(name: "NotesShared", package: "Notes")"#))
        #expect(frontend.contains(#".package(name: "Notes", path: "..")"#))
        #expect(files["Package.swift"]?.contains(#".library(name: "NotesShared", targets: ["NotesShared"])"#) == true)
        #expect(files["Sources/Notes/main.swift"]?.contains(#"forResource: "Web""#) == true)
        #expect(files["Frontend/Sources/NotesFrontend/main.swift"]?.contains("NotesAPICommands.Client(Wings.invoker)") == true)
        #expect(files["Frontend/Sources/NotesFrontend/main.swift"]?.contains(#""\(result.text) (#\(result.count))""#) == true)
        #expect(files["Tests/Frontend/wings-mocks.js"] == nil)
        // Both templates share the API and the page spec.
        let js = try NewProject.files(name: "Notes", template: "js", wings: .github)
        #expect(files["Tests/PageSpecs/app.js"] == js["Tests/PageSpecs/app.js"])
        #expect(files["Sources/NotesShared/NotesAPI.swift"] == js["Sources/NotesShared/NotesAPI.swift"])

        let config = NewProject.config(name: "Notes", template: "swift")
        #expect(config.frontend == .init(kind: "swift", path: "Sources/Notes/Web", package: "Frontend", product: "NotesFrontend"))
        #expect(config.types == nil)
    }

    @Test func unknownTemplatesAreRejected() {
        #expect(throws: CLIError.self) { try NewProject.files(name: "Notes", template: "react", wings: .github) }
    }

    @Test func shippedMocksMatchTheRepository() throws {
        // The CLI bundles copies of JavaScript/wings-mocks.*; they must not drift.
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../JavaScript").standardizedFileURL
        let files = try NewProject.files(name: "Notes", template: "js", wings: .github)
        for name in ["wings-mocks.js", "wings-mocks.d.ts"] {
            let original = try String(contentsOf: repo.appending(path: name), encoding: .utf8)
            #expect(files["Tests/Frontend/\(name)"] == original, "Sources/WingsCLI/Resources/\(name) differs from JavaScript/\(name)")
        }
    }

    @Test func createWritesTheProjectConfigAndTypes() throws {
        let root = try NewProject.create(name: "Notes", template: "js", wings: .github, in: folder)
        let config = try ProjectConfig.load(from: root)
        #expect(config == NewProject.config(name: "Notes"))
        let types = try String(contentsOf: root.appending(path: try #require(config.types)), encoding: .utf8)
        #expect(types.contains("greet: { args: { name: string }; result: Greeting };"))
        #expect(throws: CLIError.self) { try NewProject.create(name: "Notes", template: "js", wings: .github, in: folder) }
    }

    @Test func typesOnlyRewritesWhenSomethingChanged() throws {
        let root = try NewProject.create(name: "Notes", template: "js", wings: .github, in: folder)
        let config = try ProjectConfig.load(from: root)
        let file = root.appending(path: try #require(config.types))
        let before = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        Thread.sleep(forTimeInterval: 0.05)
        try Commands.types(root: root, config: config, quiet: true)
        let after = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        #expect(before == after) // no rewrite → no needless reload in wings dev
    }

    @Test func missingConfigExplainsWhatToDo() {
        do {
            _ = try ProjectConfig.load(from: folder)
            Issue.record("should throw")
        } catch {
            #expect("\(error)".contains("wings new"))
        }
    }

    @Test func keepsTheErrorsOfAFailedFrontendBuildForTheRunningApp() throws {
        #expect(WasmFrontend.errorSummary(of: "note: x\nmain.swift:1: error: no\nmore\n") == "main.swift:1: error: no")
        #expect(WasmFrontend.errorSummary(of: "killed") == "killed")
        let web = FileManager.default.temporaryDirectory.appending(path: "wings-web-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: web) }
        try WasmFrontend.writeBuildError("frontend build failed", to: web) // also before the first successful build
        #expect(try String(contentsOf: web.appending(path: "app/.build-error.txt"), encoding: .utf8) == "frontend build failed")
    }

    @Test func echoesCapturedOutputAndStillReturnsIt() throws {
        let result = try run(["swift", "--version"], in: FileManager.default.temporaryDirectory, capture: true, echo: true)
        #expect(result.status == 0 && result.output.contains("Swift"))
    }
}
