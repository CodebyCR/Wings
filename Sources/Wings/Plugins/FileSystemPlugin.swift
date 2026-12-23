//
//  FileSystemPlugin.swift
//  Wings
//
//  Files for pages, limited to folders the app names and to what the user picks in a dialog
//  (`DialogPlugin`). Paths are `$name/sub/file.txt` or absolute ones from a dialog.
//

import Foundation

/// Commands: `fs.readText`, `fs.writeText`, `fs.list`, `fs.exists`, `fs.makeDirectory`, `fs.remove`,
/// `fs.rename`, and binary (`wings.invokeBinary`) `fs.read`, `fs.write`.
///
///     app.install(FileSystemPlugin(folders: [.init("notes", at: notesFolder, access: .readWrite)]), DialogPlugin())
///     // page: await wings.invoke("fs.writeText", { path: "$notes/todo.md", contents: "…" })
///
/// Errors: `forbidden_path`, `not_found`, `already_exists`, `not_text`, `file_failed`. What a dialog opened is
/// open to every window; limit a window with `Capabilities`.
public struct FileSystemPlugin: WingsPlugin {
    public struct Folder: Sendable {
        public var name: String
        public var url: URL
        public var access: FileAccess

        /// - Parameters:
        ///   - name: how pages address it: `"notes"` → `$notes/…`.
        ///   - url: the folder.
        ///   - access: whether pages may change it, too.
        public init(_ name: String, at url: URL, access: FileAccess = .read) {
            self.name = name
            self.url = url
            self.access = access
        }
    }

    public struct Entry: Codable, Sendable, Equatable {
        public var name: String
        /// For the next command, in the form the folder was asked for (`$notes/sub` → `$notes/sub/a.md`).
        public var path: String
        public var isDirectory: Bool
        public var size: Int
        /// Milliseconds since 1970, for `new Date(modified)`.
        public var modified: Double
    }

    struct WriteText: Codable, Sendable { var path: String; var contents: String }
    struct Remove: Codable, Sendable { var path: String; var recursive: Bool? }
    struct Rename: Codable, Sendable { var from: String; var to: String }

    let folders: [Folder]

    public init(folders: [Folder] = []) {
        self.folders = folders
    }

    public func install(in app: WingsApp) {
        let scope = app.fileScope
        for folder in folders { scope.addFolder(folder.name, at: folder.url, access: folder.access) }
        let commands = app.commands

        commands.register("fs.readText") { (arguments: PathArguments) throws -> String in
            let data = try Self.read(arguments.path, scope)
            guard let text = String(validating: data, as: UTF8.self) else {
                throw CommandError(code: "not_text", message: "'\(arguments.path)' is not UTF-8 text; use fs.read.")
            }
            return text
        }
        commands.registerBinary("fs.read") { (arguments: PathArguments, _) in
            let data = try Self.read(arguments.path, scope)
            return BinaryPayload(data, contentType: AssetResolver.mimeType(for: URL(fileURLWithPath: arguments.path)))
        }
        commands.register("fs.writeText") { (arguments: WriteText) in
            try Self.write(Data(arguments.contents.utf8), to: arguments.path, scope)
            return NoOutput()
        }
        commands.registerBinary("fs.write") { (arguments: PathArguments, body: BinaryPayload) in
            try Self.write(body.data, to: arguments.path, scope)
            return BinaryPayload(Data())
        }
        commands.register("fs.list") { (arguments: PathArguments) in try Self.list(arguments.path, scope) }
        commands.register("fs.exists") { (arguments: PathArguments) in
            FileManager.default.fileExists(atPath: try scope.resolve(arguments.path, for: .read).path)
        }
        commands.register("fs.makeDirectory") { (arguments: PathArguments) in
            let url = try scope.resolve(arguments.path, for: .readWrite)
            try Self.reporting(arguments.path) { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
            return NoOutput()
        }
        commands.register("fs.remove") { (arguments: Remove) in
            let url = try scope.resolve(arguments.path, for: .readWrite, target: .entry)
            try Self.reporting(arguments.path) {
                let type = try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
                if type == .typeDirectory, arguments.recursive != true,
                   try !FileManager.default.contentsOfDirectory(atPath: url.path).isEmpty {
                    throw CommandError(code: "file_failed", message: "'\(arguments.path)' is not empty; pass recursive: true.")
                }
                try FileManager.default.removeItem(at: url)
            }
            return NoOutput()
        }
        commands.register("fs.rename") { (arguments: Rename) in
            let from = try scope.resolve(arguments.from, for: .readWrite, target: .entry)
            let to = try scope.resolve(arguments.to, for: .readWrite, target: .entry)
            try Self.reporting(arguments.from) {
                // Not left to moveItem, which reports an existing target differently on Windows. The same name in
                // another case is the file itself on most Macs and on Windows.
                let sameFile = from.path.lowercased() == to.path.lowercased()
                if !sameFile, (try? FileManager.default.attributesOfItem(atPath: to.path)) != nil {
                    throw CommandError(code: "already_exists", message: "'\(arguments.to)' exists already.")
                }
                #if os(Windows)
                if sameFile { // moveItem refuses to change only the case
                    let between = from.deletingLastPathComponent().appending(path: ".wings-\(UUID().uuidString)")
                    try FileManager.default.moveItem(at: from, to: between)
                    do {
                        try FileManager.default.moveItem(at: between, to: to)
                    } catch {
                        try? FileManager.default.moveItem(at: between, to: from)
                        throw error
                    }
                    return
                }
                #endif
                try FileManager.default.moveItem(at: from, to: to)
            }
            return NoOutput()
        }
    }

    private nonisolated static func read(_ path: String, _ scope: FileScope) throws -> Data {
        let url = try scope.resolve(path, for: .read)
        return try reporting(path) { try Data(contentsOf: url) }
    }

    private nonisolated static func write(_ data: Data, to path: String, _ scope: FileScope) throws {
        let url = try scope.resolve(path, for: .readWrite)
        try reporting(path) { try data.write(to: url, options: .atomic) }
    }

    private nonisolated static func list(_ path: String, _ scope: FileScope) throws -> [Entry] {
        let url = try scope.resolve(path, for: .read)
        return try reporting(path) {
            let prefix = path.hasSuffix("/") ? path : path + "/"
            return try FileManager.default.contentsOfDirectory(atPath: url.path).sorted().compactMap { name in
                // Of the entry itself: a link's target may be outside. Gone in the meantime: left out.
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.appending(path: name).path) else { return nil }
                return Entry(
                    name: name, path: prefix + name, isDirectory: attributes[.type] as? FileAttributeType == .typeDirectory,
                    size: (attributes[.size] as? NSNumber)?.intValue ?? 0,
                    modified: ((attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) * 1000
                )
            }
        }
    }

    /// Runs `body`, turning file errors into codes that name the page's path, not the real one.
    private nonisolated static func reporting<Result>(_ path: String, _ body: () throws -> Result) throws -> Result {
        do {
            return try body()
        } catch let error as CommandError {
            throw error
        } catch let error as CocoaError {
            switch error.code {
            case .fileNoSuchFile, .fileReadNoSuchFile:
                throw CommandError(code: "not_found", message: "'\(path)' doesn't exist.")
            case .fileWriteFileExists:
                throw CommandError(code: "already_exists", message: "The target of '\(path)' exists already.")
            default:
                throw CommandError(code: "file_failed", message: "'\(path)': error \(error.code.rawValue).")
            }
        } catch {
            throw CommandError(code: "file_failed", message: "'\(path)' failed.")
        }
    }
}
