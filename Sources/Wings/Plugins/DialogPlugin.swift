//
//  DialogPlugin.swift
//  Wings
//
//  The system's file and message dialogs, for pages (`DialogPlugin`) and for Swift (`WingsWindow`).
//

import Foundation

/// What a file dialog asks for.
public struct FileDialog: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case openFile
        case openFiles
        case openFolder
        /// A place to write to; the file may not exist yet.
        case saveFile(suggestedName: String?)
    }

    /// Files to choose from: `Filter("Images", ["png", "jpg"])`.
    public struct Filter: Codable, Sendable, Equatable {
        public var name: String
        /// Without dot.
        public var extensions: [String]

        public init(_ name: String, _ extensions: [String]) {
            self.name = name
            self.extensions = extensions
        }
    }

    public var kind: Kind
    public var title: String?
    public var filters: [Filter]

    public init(_ kind: Kind, title: String? = nil, filters: [Filter] = []) {
        self.kind = kind
        self.title = title
        self.filters = filters
    }
}

/// A message with one button, or two when `isQuestion`.
public struct MessageDialog: Sendable, Equatable {
    public enum Style: String, Codable, Sendable {
        case info, warning, error
    }

    public var title: String
    public var message: String
    public var style: Style
    /// Offers Cancel next to OK.
    public var isQuestion: Bool

    public init(title: String, message: String = "", style: Style = .info, isQuestion: Bool = false) {
        self.title = title
        self.message = message
        self.style = style
        self.isQuestion = isQuestion
    }
}

extension WingsWindow {
    /// Shows a file dialog over this window. Empty if the user cancelled.
    public func chooseFiles(_ dialog: FileDialog) async -> [URL] {
        if let answer = app.nextTestAnswer() { return answer.paths?.compactMap(app.fileScope.expand) ?? [] }
        return await platformWindow.chooseFiles(dialog)
    }

    /// Shows a message over this window and waits for the user. False if they cancelled.
    @discardableResult
    public func show(_ dialog: MessageDialog) async -> Bool {
        if let answer = app.nextTestAnswer() { return answer.ok ?? false }
        return await platformWindow.show(dialog)
    }
}

/// Commands: `dialog.open`, `dialog.save`, `dialog.message`, `dialog.confirm`. What the user picks is opened for
/// `FileSystemPlugin` (read and write), if that is installed too.
///
///     const [path] = await wings.invoke("dialog.open", { filters: [{ name: "Text", extensions: ["md", "txt"] }] });
public struct DialogPlugin: WingsPlugin {
    struct Open: Codable, Sendable {
        var title: String?
        var multiple: Bool?
        var folder: Bool?
        var filters: [FileDialog.Filter]?
    }
    struct Save: Codable, Sendable {
        var title: String?
        var suggestedName: String?
        var filters: [FileDialog.Filter]?
    }
    struct Message: Codable, Sendable {
        var title: String
        var message: String?
        var style: MessageDialog.Style?
    }

    public init() {}

    public func install(in app: WingsApp) {
        app.commands.register("dialog.open") { @MainActor [weak app] (arguments: Open) async throws -> [String] in
            let (app, window) = try Self.caller(app)
            let folder = arguments.folder == true
            let kind: FileDialog.Kind = folder ? .openFolder : arguments.multiple == true ? .openFiles : .openFile
            let urls = await window.chooseFiles(FileDialog(kind, title: arguments.title, filters: arguments.filters ?? []))
            for url in urls { app.fileScope.grant(url, access: .readWrite, isFolder: folder) }
            return urls.map(\.nativePath)
        }
        app.commands.register("dialog.save") { @MainActor [weak app] (arguments: Save) async throws -> String? in
            let (app, window) = try Self.caller(app)
            // A name, not a path: the user decides where.
            let name = arguments.suggestedName?.split(whereSeparator: { "/\\".contains($0) }).last.map(String.init)
            let urls = await window.chooseFiles(FileDialog(.saveFile(suggestedName: name), title: arguments.title, filters: arguments.filters ?? []))
            for url in urls { app.fileScope.grant(url, access: .readWrite, isFolder: false) }
            return urls.first?.nativePath
        }
        for (name, isQuestion) in [("dialog.message", false), ("dialog.confirm", true)] {
            app.commands.register(name) { @MainActor [weak app] (arguments: Message) async throws -> Bool in
                await (try Self.caller(app)).window.show(MessageDialog(
                    title: arguments.title, message: arguments.message ?? "", style: arguments.style ?? .info, isQuestion: isQuestion
                ))
            }
        }
    }

    @MainActor
    private static func caller(_ app: WingsApp?) throws -> (app: WingsApp, window: WingsWindow) {
        guard let app, let window = app.callingWindow else {
            throw CommandError(code: "no_window", message: "The window that asked for the dialog is gone.")
        }
        return (app, window)
    }
}
