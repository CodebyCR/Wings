import Markdown
import MarkdownViewerShared

/// Markdown → HTML. The file may come from anywhere, so HTML in it is shown as text, and links keep only
/// addresses that are safe to open. (Wings' Content-Security-Policy blocks scripts as well.)
public struct HTMLRenderer: MarkupVisitor {
    public typealias Result = String

    private var headings: [OutlineEntry] = []
    private var usedIDs: Set<String> = []

    public static func render(_ source: String, name: String) -> RenderedDocument {
        var renderer = HTMLRenderer()
        let html = renderer.visit(Document(parsing: source))
        return RenderedDocument(name: name, html: html, headings: renderer.headings)
    }

    static func escape(_ text: String) -> String {
        var result = ""
        for character in text.unicodeScalars {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            default: result.unicodeScalars.append(character)
            }
        }
        return result
    }

    /// Web and mail links open in the system's apps, `#…` scrolls. Anything else has no place to go here.
    static func isSafeLink(_ destination: String) -> Bool {
        let lowercased = destination.lowercased()
        return ["https://", "http://", "mailto:", "#"].contains { lowercased.hasPrefix($0) }
    }

    /// `Getting Started!` → `getting-started`, and `getting-started-1` for the next one.
    private mutating func makeID(_ text: String) -> String {
        let base = text.lowercased()
            .map { $0.isLetter || $0.isNumber ? String($0) : $0 == " " || $0 == "-" ? "-" : "" }
            .joined()
        var id = base.isEmpty ? "section" : base
        var number = 1
        while !usedIDs.insert(id).inserted {
            id = "\(base.isEmpty ? "section" : base)-\(number)"
            number += 1
        }
        return id
    }

    private mutating func children(of markup: any Markup) -> String {
        var html = ""
        for child in markup.children { html += visit(child) }
        return html
    }

    private mutating func wrap(_ tag: String, _ markup: any Markup) -> String {
        "<\(tag)>\(children(of: markup))</\(tag)>"
    }

    // MARK: Blocks

    public mutating func defaultVisit(_ markup: any Markup) -> String { children(of: markup) }

    public mutating func visitHeading(_ heading: Heading) -> String {
        let text = heading.plainText
        let id = makeID(text)
        headings.append(OutlineEntry(id: id, level: heading.level, text: text))
        return "<h\(heading.level) id=\"\(Self.escape(id))\">\(children(of: heading))</h\(heading.level)>\n"
    }

    public mutating func visitParagraph(_ paragraph: Paragraph) -> String { wrap("p", paragraph) + "\n" }
    public mutating func visitBlockQuote(_ quote: BlockQuote) -> String { wrap("blockquote", quote) + "\n" }
    public mutating func visitUnorderedList(_ list: UnorderedList) -> String { wrap("ul", list) + "\n" }
    public mutating func visitThematicBreak(_ line: ThematicBreak) -> String { "<hr>\n" }

    public mutating func visitOrderedList(_ list: OrderedList) -> String {
        "<ol start=\"\(list.startIndex)\">\(children(of: list))</ol>\n"
    }

    public mutating func visitListItem(_ item: ListItem) -> String {
        guard let checkbox = item.checkbox else { return wrap("li", item) }
        let box = "<input type=\"checkbox\" disabled\(checkbox == .checked ? " checked" : "")>"
        return "<li class=\"task\">\(box)<div>\(children(of: item))</div></li>"
    }

    public mutating func visitCodeBlock(_ block: CodeBlock) -> String {
        "<pre><code>\(Self.escape(block.code))</code></pre>\n"
    }

    public mutating func visitHTMLBlock(_ html: HTMLBlock) -> String {
        "<pre><code>\(Self.escape(html.rawHTML))</code></pre>\n"
    }

    public mutating func visitTable(_ table: Table) -> String {
        let head = row(table.head, "th")
        var body = ""
        for child in table.body.children { body += row(child, "td") }
        return "<table><thead>\(head)</thead><tbody>\(body)</tbody></table>\n"
    }

    private mutating func row(_ row: any Markup, _ cellTag: String) -> String {
        var html = "<tr>"
        for cell in row.children { html += wrap(cellTag, cell) }
        return html + "</tr>"
    }

    // MARK: Inline

    public mutating func visitText(_ text: Text) -> String { Self.escape(text.string) }
    public mutating func visitEmphasis(_ emphasis: Emphasis) -> String { wrap("em", emphasis) }
    public mutating func visitStrong(_ strong: Strong) -> String { wrap("strong", strong) }
    public mutating func visitStrikethrough(_ text: Strikethrough) -> String { wrap("del", text) }
    public mutating func visitInlineCode(_ code: InlineCode) -> String { "<code>\(Self.escape(code.code))</code>" }
    public mutating func visitInlineHTML(_ html: InlineHTML) -> String { Self.escape(html.rawHTML) }
    public mutating func visitSoftBreak(_ softBreak: SoftBreak) -> String { "\n" }
    public mutating func visitLineBreak(_ lineBreak: LineBreak) -> String { "<br>" }

    public mutating func visitLink(_ link: Link) -> String {
        guard let destination = link.destination, Self.isSafeLink(destination) else { return children(of: link) }
        return "<a href=\"\(Self.escape(destination))\">\(children(of: link))</a>"
    }

    /// Images would need the file's folder opened to the page; this viewer shows their description.
    public mutating func visitImage(_ image: Image) -> String {
        "<span class=\"image\">\(Self.escape(image.plainText.isEmpty ? image.source ?? "" : image.plainText))</span>"
    }
}
