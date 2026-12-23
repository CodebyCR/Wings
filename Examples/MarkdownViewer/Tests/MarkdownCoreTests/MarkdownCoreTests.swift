import Foundation
import Testing
@testable import MarkdownCore

@Suite("HTMLRenderer")
struct HTMLRendererTests {
    func html(_ source: String) -> String {
        HTMLRenderer.render(source, name: "a.md").html.trimmingCharacters(in: .newlines)
    }

    @Test func rendersInlineText() {
        #expect(html("a **b** *c* `d<e` ~~f~~") == "<p>a <strong>b</strong> <em>c</em> <code>d&lt;e</code> <del>f</del></p>")
    }

    @Test func rendersTablesAndTasks() {
        #expect(html("| A |\n|---|\n| 1 |") == "<table><thead><tr><th>A</th></tr></thead><tbody><tr><td>1</td></tr></tbody></table>")
        #expect(html("- [x] done").contains("<input type=\"checkbox\" disabled checked>"))
        #expect(html("3. three").hasPrefix("<ol start=\"3\">"))
    }

    @Test(arguments: [
        "<script>alert(1)</script>",
        "a <img src=x onerror=alert(1)> b",
        "```\n<script>\n```",
        "![<script>](x)",
        "# <script>",
        "[a](<https://x/\"><script>>)",
    ])
    func htmlInTheFileStaysText(source: String) {
        #expect(!html(source).contains("<script"))
        #expect(!html(source).contains("<img"))
    }

    @Test func keepsOnlySafeLinks() {
        #expect(html("[a](https://example.com)") == "<p><a href=\"https://example.com\">a</a></p>")
        #expect(html("[a](#b)") == "<p><a href=\"#b\">a</a></p>")
        for destination in ["javascript:alert(1)", "JavaScript:alert(1)", "file:///etc/passwd", "wings://app/", "other.md"] {
            #expect(html("[a](\(destination))") == "<p>a</p>")
        }
    }

    @Test func outlineHasUniqueIDs() {
        let document = HTMLRenderer.render("# Über uns!\n## News\n## News\n## 🪽", name: "a.md")
        #expect(document.headings.map(\.id) == ["über-uns", "news", "news-1", "section"])
        #expect(document.headings.map(\.level) == [1, 2, 2, 2])
        #expect(document.html.contains("<h2 id=\"news-1\">News</h2>"))
    }
}

@Suite("OpenDocument")
struct OpenDocumentTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "markdown-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func write(_ text: String, to name: String) throws -> URL {
        let file = folder.appending(path: name)
        try text.write(to: file, atomically: false, encoding: .utf8)
        return file
    }

    @Test func noticesASavedFile() async throws {
        let file = try write("one", to: "a.md")
        let document = try OpenDocument(file)
        #expect(await document.reloadIfChanged() == nil)
        _ = try write("one, two", to: "a.md")
        #expect(await document.reloadIfChanged()?.html == "<p>one, two</p>\n")
        #expect(await document.reloadIfChanged() == nil)
        try FileManager.default.removeItem(at: file) // gone for a moment, as some editors do
        #expect(await document.reloadIfChanged() == nil)
        _ = try write("three", to: "a.md")
        #expect(await document.reloadIfChanged()?.html == "<p>three</p>\n")
    }

    @Test func keepsTheDocumentIfAnotherCantBeRead() async throws {
        let document = try OpenDocument(write("one", to: "a.md"))
        await #expect(throws: (any Error).self) { try await document.open(folder.appending(path: "missing.md")) }
        #expect(await document.rendered.name == "a.md")
        #expect(try await document.open(write("two", to: "b.md")).name == "b.md")
    }
}
