import Foundation
import Testing
@testable import Wings

/// Which paths pages may use, on real files.
@Suite("File scope")
struct FileScopeTests {
    let base: URL
    let scope = FileScope()

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "wings-fs-\(UUID().uuidString)")
        for folder in ["notes/sub", "notes-private", "readonly"] {
            try FileManager.default.createDirectory(at: base.appending(path: folder), withIntermediateDirectories: true)
        }
        for file in ["notes/a.txt", "notes-private/secret.txt", "readonly/r.txt", "outside.txt"] {
            try Data(file.utf8).write(to: base.appending(path: file))
        }
        scope.addFolder("notes", at: base.appending(path: "notes"), access: .readWrite)
        scope.addFolder("ro", at: base.appending(path: "readonly"), access: .read)
    }

    func allows(_ path: String, _ access: FileAccess = .read, _ target: FileScope.Target = .contents) -> Bool {
        (try? scope.resolve(path, for: access, target: target)) != nil
    }

    @Test func namedFoldersAndWhatIsInThem() {
        #expect(allows("$notes") && allows("$notes/") && allows("$notes/a.txt", .readWrite))
        #expect(allows("$notes/sub/new/deep.txt", .readWrite)) // doesn't exist yet
        #expect(allows(base.appending(path: "notes/a.txt").nativePath))
        #expect(allows("$ro/r.txt") && !allows("$ro/r.txt", .readWrite))
    }

    @Test(arguments: [
        "$other/a.txt", "$notes/../outside.txt", "$notes/sub/../../outside.txt", "..", "a.txt", "", "$", "$notes\0/a.txt", "~/x",
    ])
    func refusesEverythingElse(path: String) {
        #expect(!allows(path) && !allows(path, .readWrite))
    }

    @Test func siblingsWithTheSamePrefixAreOutside() {
        #expect(!allows(base.appending(path: "notes-private/secret.txt").nativePath))
        #expect(!allows(base.appending(path: "outside.txt").nativePath))
        #expect(!allows(base.nativePath))
    }

    @Test func aGrantedFolderCannotBeRemovedItself() {
        #expect(!allows("$notes", .readWrite, .entry) && !allows("$notes/", .readWrite, .entry))
        #expect(allows("$notes/sub", .readWrite, .entry))
    }

    @Test func dialogsOpenOneFileOrAFolder() {
        let file = base.appending(path: "outside.txt")
        scope.grant(file, access: .readWrite, isFolder: false)
        #expect(allows(file.nativePath, .readWrite))
        #expect(!allows(base.appending(path: "notes-private/secret.txt").nativePath))
        scope.grant(base.appending(path: "notes-private"), access: .read, isFolder: true)
        #expect(allows(base.appending(path: "notes-private/secret.txt").nativePath))
        #expect(!allows(base.appending(path: "notes-private/secret.txt").nativePath, .readWrite))
    }

    #if !os(Windows) // creating symlinks needs a privilege there
    @Test func symlinksDoNotLeadOut() throws {
        let files = FileManager.default
        func link(_ name: String, to target: String) throws {
            try files.createSymbolicLink(at: base.appending(path: "notes/\(name)"), withDestinationURL: base.appending(path: target))
        }
        try link("folder", to: "notes-private")
        try link("file", to: "outside.txt")
        try link("broken", to: "not-there.txt")
        try link("inside", to: "notes/a.txt")
        #expect(!allows("$notes/folder/secret.txt") && !allows("$notes/folder/new.txt", .readWrite))
        #expect(!allows("$notes/file") && !allows("$notes/broken", .readWrite)) // writing would create the target
        #expect(allows("$notes/inside", .readWrite))
        // Removing a link removes the link.
        #expect(try scope.resolve("$notes/file", for: .readWrite, target: .entry).lastPathComponent == "file")
        #expect(!allows("$notes/folder/secret.txt", .readWrite, .entry))
    }
    #endif
}

/// The commands behind the plugins, called the way a page calls them.
@MainActor
@Suite("Plugins")
struct PluginTests {
    let platform = FakePlatform()
    let app: WingsApp
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wings-plugin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "notes"), withIntermediateDirectories: true)
        app = WingsApp(
            frontend: URL(fileURLWithPath: "/nonexistent"), options: WindowOptions(title: "Test"), platform: platform, transport: .fetch
        )
    }

    /// The reply's `value`, or its error code as `"!code"`.
    func call(_ command: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        if app.windows.isEmpty { app.launch() }
        let dispatcher = platform.windows[0].setup.ipc.dispatcher
        let json = String(decoding: try JSONSerialization.data(withJSONObject: arguments), as: UTF8.self)
        let reply = await dispatcher.dispatch(InvokeRequest(
            command: command, argumentsJSON: json, origin: URL(string: "wings://app"), isMainFrame: true, invokeKey: dispatcher.invokeKey
        ))
        let object = try #require(JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])
        if let error = object["error"] as? [String: Any] { return "!\(error["code"] ?? "")" }
        return object["value"] is NSNull ? nil : object["value"]
    }

    @Test func nothingIsThereUntilInstalled() async throws {
        for command in ["fs.readText", "dialog.open", "clipboard.readText"] {
            #expect(try await call(command, ["path": "x"]) as? String == "!unknown_command")
        }
        #expect(app.commands.commandNames.isEmpty && app.commands.binaryCommandNames.isEmpty)
        app.install(ClipboardPlugin(allowsReading: false))
        #expect(app.commands.commandNames == ["clipboard.writeText"])
    }

    @Test func filesFromWritingToRemoving() async throws {
        app.install(FileSystemPlugin(folders: [.init("notes", at: folder.appending(path: "notes"), access: .readWrite)]))
        #expect(try await call("fs.writeText", ["path": "$notes/a.md", "contents": "Grüße 🪽"]) == nil)
        #expect(try await call("fs.readText", ["path": "$notes/a.md"]) as? String == "Grüße 🪽")
        #expect(try await call("fs.exists", ["path": "$notes/a.md"]) as? Bool == true)
        #expect(try await call("fs.exists", ["path": "$notes/b.md"]) as? Bool == false)
        #expect(try await call("fs.makeDirectory", ["path": "$notes/x/y"]) == nil)
        #expect(try await call("fs.rename", ["from": "$notes/a.md", "to": "$notes/x/b.md"]) == nil)
        let entries = try #require(try await call("fs.list", ["path": "$notes/x"]) as? [[String: Any]])
        #expect(entries.map { $0["path"] as? String } == ["$notes/x/b.md", "$notes/x/y"])
        #expect(entries.map { $0["isDirectory"] as? Bool } == [false, true])
        #expect(entries[0]["size"] as? Int == Data("Grüße 🪽".utf8).count)
        #expect(try await call("fs.remove", ["path": "$notes/x"]) as? String == "!file_failed") // not empty
        #expect(try await call("fs.remove", ["path": "$notes/x", "recursive": true]) == nil)
        #expect((try await call("fs.list", ["path": "$notes"]) as? [Any])?.isEmpty == true)
    }

    @Test func fileErrorsHaveCodesAndHideRealPaths() async throws {
        app.install(FileSystemPlugin(folders: [.init("notes", at: folder.appending(path: "notes"), access: .readWrite)]))
        #expect(try await call("fs.readText", ["path": "$notes/none"]) as? String == "!not_found")
        #expect(try await call("fs.list", ["path": "$notes/none"]) as? String == "!not_found")
        #expect(try await call("fs.remove", ["path": "$notes/none"]) as? String == "!not_found")
        #expect(try await call("fs.writeText", ["path": folder.appending(path: "out.txt").nativePath, "contents": ""]) as? String == "!forbidden_path")
        try Data([0xFF, 0xFE, 0x00]).write(to: folder.appending(path: "notes/bytes"))
        #expect(try await call("fs.readText", ["path": "$notes/bytes"]) as? String == "!not_text")
        for name in ["one", "two"] { _ = try await call("fs.writeText", ["path": "$notes/\(name)", "contents": name]) }
        #expect(try await call("fs.rename", ["from": "$notes/one", "to": "$notes/two"]) as? String == "!already_exists")
        #expect(try await call("fs.readText", ["path": "$notes/two"]) as? String == "two") // not overwritten
        #expect(try await call("fs.readText", ["path": "$notes/one"]) as? String == "one")
        #expect(try await call("fs.rename", ["from": "$notes/one", "to": "$notes/ONE"]) == nil)
    }

    @Test func aPickedFileIsOpenAfterwards() async throws {
        app.install(FileSystemPlugin(), DialogPlugin())
        app.launch()
        let file = folder.appending(path: "picked.txt")
        try Data("hi".utf8).write(to: file)
        #expect(try await call("fs.readText", ["path": file.nativePath]) as? String == "!forbidden_path")
        #expect((try await call("dialog.open") as? [Any])?.isEmpty == true) // cancelled

        platform.windows[0].picks = [file]
        let filters: [[String: Any]] = [["name": "Text", "extensions": ["txt"]]]
        #expect(try await call("dialog.open", ["title": "Open", "filters": filters]) as? [String] == [file.nativePath])
        #expect(platform.windows[0].dialogs.last == FileDialog(.openFile, title: "Open", filters: [.init("Text", ["txt"])]))
        #expect(try await call("fs.readText", ["path": file.nativePath]) as? String == "hi")
        #expect(try await call("fs.readText", ["path": folder.appending(path: "notes").nativePath]) as? String == "!forbidden_path")
    }

    @Test func dialogsAskForWhatThePageWants() async throws {
        app.install(FileSystemPlugin(), DialogPlugin())
        app.launch()
        let window = platform.windows[0]
        #expect(try await call("dialog.save", ["suggestedName": "../../etc/a.md"]) == nil)
        #expect(window.dialogs.last?.kind == .saveFile(suggestedName: "a.md"))
        let target = folder.appending(path: "new.md")
        window.picks = [target]
        #expect(try await call("dialog.save") as? String == target.nativePath)
        #expect(try await call("fs.writeText", ["path": target.nativePath, "contents": "x"]) == nil)
        _ = try await call("dialog.open", ["multiple": true])
        #expect(window.dialogs.last?.kind == .openFiles)
        window.picks = [folder]
        _ = try await call("dialog.open", ["folder": true])
        #expect(window.dialogs.last?.kind == .openFolder)
        #expect((try await call("fs.list", ["path": folder.nativePath]) as? [Any])?.count == 2)

        #expect(try await call("dialog.confirm", ["title": "Sure?", "style": "warning"]) as? Bool == true)
        #expect(window.messages.last == MessageDialog(title: "Sure?", style: .warning, isQuestion: true))
        _ = try await call("dialog.message", ["title": "Done", "message": "Saved."])
        #expect(window.messages.last == MessageDialog(title: "Done", message: "Saved."))
    }

    @Test func notifications() async throws {
        app.install(NotificationPlugin())
        #expect(try await call("notification.show", ["title": "Done", "body": "3 files"]) as? Bool == true)
        #expect(try await call("notification.show", ["title": "Done"]) as? Bool == true)
        #expect(platform.notifications == [AppNotification(title: "Done", body: "3 files"), AppNotification(title: "Done")])
    }

    @Test func clipboard() async throws {
        app.install(ClipboardPlugin())
        #expect(try await call("clipboard.readText") == nil)
        #expect(try await call("clipboard.writeText", ["text": "ä"]) == nil)
        #expect(try await call("clipboard.readText") as? String == "ä")
    }
}
