import Foundation
import Testing
@testable import WingsTypeGen

@Suite("wings-typegen")
struct TypeScriptGeneratorTests {
    func generate(_ source: String) -> TypeScriptGenerator.Result {
        TypeScriptGenerator().generate(sources: [(name: "Shared.swift", text: source)], moduleName: "Shared")
    }

    func fixture() throws -> String {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appending(path: "../TypeScriptFixtures/NotesShared/NotesShared.swift").standardizedFileURL
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test func fixtureCoversCommandsEventsAndTypes() throws {
        let result = generate(try fixture())
        #expect(result.warnings.isEmpty, "\(result.warnings)")
        let ts = result.typeScript
        // Commands: parameters by internal name, optionals may be left out, Void → null.
        #expect(ts.contains(#"add: { args: { text: string; priority: Priority; due?: number | null }; result: Note }; // NotesAPI.add"#))
        #expect(ts.contains(#"find: { args: { id: number }; result: Note | null };"#))
        #expect(ts.contains(#"clear: { args: Record<string, never>; result: null };"#))
        // Events by their `static let name`.
        #expect(ts.contains(#""notes/saved": NoteSaved;"#))
        // Types: raw-value enums, Date/Data as JSON shapes, computed/static/constant properties left out.
        #expect(ts.contains(#"export type Priority = "low" | "normal" | "urgent";"#))
        #expect(ts.contains("export type Level = 1 | 2;"))
        #expect(ts.contains("  due?: number | null;"))
        #expect(ts.contains("  attachments: Record<string, string>;"))
        #expect(!ts.contains("computed") && !ts.contains("maxLength") && !ts.contains("kind"))
        // CodingKeys rename and drop properties.
        #expect(ts.contains("export interface Renamed {\n  public_name: string;\n}"))
    }

    @Test func onlyReachableTypesAreDeclared() {
        let ts = generate("""
            struct Unused: Codable { var x: Int }
            struct Used: Codable { var inner: Inner }
            struct Inner: Codable { var y: [Int] }
            @WingsAPI protocol API { func get() async throws -> Used }
            """).typeScript
        #expect(ts.contains("export interface Used"))
        #expect(ts.contains("export interface Inner"))
        #expect(!ts.contains("Unused"))
    }

    @Test func warnsAboutWhatJSONCantBeTypedAs() {
        let result = generate("""
            enum Shape: Codable { case circle(radius: Double) }
            struct Box: Codable { var shape: Shape; var guess = 3; var byPoint: [Point: Int]; var other: External }
            struct Point: Codable, Hashable { var x: Int }
            @WingsAPI protocol API { func box() async throws -> Box }
            """)
        #expect(result.typeScript.contains("export type Shape = unknown;"))
        #expect(result.warnings.contains { $0.contains("Shape is an enum without String/Int raw values") })
        #expect(result.warnings.contains { $0.contains("Box.guess has no type annotation") })
        #expect(result.warnings.contains { $0.contains("Dictionary keys of type Point") })
        #expect(result.warnings.contains { $0.contains("Type External isn't declared") })
    }

    @Test func protocolsWithoutWingsAPIAreIgnored() {
        let ts = generate("protocol Plain { func x() async throws -> Int }").typeScript
        #expect(ts.contains("export interface WingsCommands {\n\n}"))
    }
}
