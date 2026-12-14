import Foundation
import Testing
@testable import WingsCLI

@Suite("wings CLI")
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
        #expect(github.contains(#".package(url: "https://github.com/CodebyCR/Wings", branch: "main")"#))
        #expect(github.contains(#".product(name: "Wings", package: "Wings")"#))
        let local = try NewProject.files(name: "Notes", template: "js", wings: .path("/Users/x/code/WingsCheckout"))["Package.swift"]!
        #expect(local.contains(#".package(path: "/Users/x/code/WingsCheckout")"#))
        #expect(local.contains(#".product(name: "Wings", package: "WingsCheckout")"#)) // identity = folder name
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
        let types = try String(contentsOf: root.appending(path: config.types), encoding: .utf8)
        #expect(types.contains("greet: { args: { name: string }; result: Greeting };"))
        #expect(throws: CLIError.self) { try NewProject.create(name: "Notes", template: "js", wings: .github, in: folder) }
    }

    @Test func typesOnlyRewritesWhenSomethingChanged() throws {
        let root = try NewProject.create(name: "Notes", template: "js", wings: .github, in: folder)
        let config = try ProjectConfig.load(from: root)
        let file = root.appending(path: config.types)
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
}
