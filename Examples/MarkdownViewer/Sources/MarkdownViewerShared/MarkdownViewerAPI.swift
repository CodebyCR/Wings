import WingsAPI

/// The commands the page may call: `await wings.invoke("openDocument")`.
@WingsAPI
public protocol MarkdownViewerAPI: Sendable {
    /// The document on screen.
    func currentDocument() async throws -> RenderedDocument
    /// Asks the user for a file and shows it. Nil if they cancelled.
    func openDocument() async throws -> RenderedDocument?
}

public struct RenderedDocument: Codable, Sendable, Equatable {
    /// The file's name, for the window title.
    public var name: String
    /// Safe to insert: everything that came from the file is escaped.
    public var html: String
    public var headings: [OutlineEntry]

    public init(name: String, html: String, headings: [OutlineEntry]) {
        self.name = name
        self.html = html
        self.headings = headings
    }
}

public struct OutlineEntry: Codable, Sendable, Equatable {
    /// `id` of the element in `html`.
    public var id: String
    public var level: Int
    public var text: String

    public init(id: String, level: Int, text: String) {
        self.id = id
        self.level = level
        self.text = text
    }
}

/// Host → page: another program saved the open file.
public struct DocumentChanged: WingsEvent, Codable, Equatable {
    public static let name = "documentChanged"
    public var document: RenderedDocument

    public init(document: RenderedDocument) {
        self.document = document
    }
}
