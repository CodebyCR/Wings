import Foundation
import MarkdownViewerShared

/// The file on screen: renders it and notices when another program saves it.
public actor OpenDocument {
    private struct Stamp: Equatable {
        var modified: Date?
        var size: Int?
    }

    public private(set) var rendered: RenderedDocument
    private var file: URL
    private var stamp: Stamp

    public init(_ file: URL) throws {
        stamp = Self.stamp(of: file)
        rendered = try Self.render(file)
        self.file = file
    }

    /// Shows another file. If it can't be read, the current one stays.
    @discardableResult
    public func open(_ file: URL) throws -> RenderedDocument {
        let newStamp = Self.stamp(of: file)
        rendered = try Self.render(file)
        self.file = file
        stamp = newStamp
        return rendered
    }

    /// The document as it is on disk now, or nil if nothing changed since the last look.
    public func reloadIfChanged() -> RenderedDocument? {
        let current = Self.stamp(of: file)
        // Some editors delete and recreate the file when saving: look again next time.
        guard current != stamp, let new = try? Self.render(file) else { return nil }
        stamp = current
        guard new != rendered else { return nil }
        rendered = new
        return new
    }

    private static func render(_ file: URL) throws -> RenderedDocument {
        HTMLRenderer.render(try String(contentsOf: file, encoding: .utf8), name: file.lastPathComponent)
    }

    private static func stamp(of file: URL) -> Stamp {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        return Stamp(modified: attributes?[.modificationDate] as? Date, size: (attributes?[.size] as? NSNumber)?.intValue)
    }
}
