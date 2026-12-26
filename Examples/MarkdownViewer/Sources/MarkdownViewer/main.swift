//
//  Markdown Viewer
//
//  Opens a Markdown file, shows it with an outline, and updates the page when the file is saved elsewhere.
//      swift run MarkdownViewer [file.md]
//

import Foundation
import MarkdownCore
import MarkdownViewerShared
import Wings

/// The host's implementation of the shared MarkdownViewerAPI.
struct MarkdownViewerService: MarkdownViewerAPI {
    let app: WingsApp
    let document: OpenDocument

    func currentDocument() async throws -> RenderedDocument {
        await document.rendered
    }

    /// The dialog belongs to the host: the page never sees a path and can't ask for a file by name.
    func openDocument() async throws -> RenderedDocument? {
        let dialog = FileDialog(.openFile, filters: [.init("Markdown", ["md", "markdown", "txt"])])
        guard let file = await app.callingWindow?.chooseFiles(dialog).first else { return nil }
        do {
            return try await document.open(file)
        } catch {
            throw CommandError(code: "unreadable_file", message: "\(file.lastPathComponent) can't be read as text.")
        }
    }
}

// VIEWER_FRONTEND=swift shows the same page written in Swift (SwiftFrontend/), for comparison.
let usesSwiftPage = ProcessInfo.processInfo.environment["VIEWER_FRONTEND"] == "swift"
let frontend = Bundle.module.url(forResource: usesSwiftPage ? "FrontendSwift" : "Frontend", withExtension: nil)!
guard !usesSwiftPage || FileManager.default.fileExists(atPath: frontend.appending(path: "app/index.js").path) else {
    print("The Swift page isn't built yet. Run Scripts/build-wasm-frontend.sh viewer in the Wings repository first.")
    exit(1)
}
let welcome = Bundle.module.url(forResource: "Welcome", withExtension: "md")!
let requested = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }

let document: OpenDocument
do {
    document = try OpenDocument(requested ?? welcome)
} catch {
    print("Can't read \(requested?.path ?? welcome.path): \(error.localizedDescription)")
    exit(1)
}

MainActor.assumeIsolated {
    let app = WingsApp(frontend: frontend, options: WindowOptions(
        title: usesSwiftPage ? "Markdown Viewer (Swift page)" : "Markdown Viewer", width: 960, height: 680, minWidth: 480, minHeight: 320,
        // The page shows files from anywhere, so it gets exactly what it needs.
        capabilities: Capabilities(commands: ["currentDocument", "openDocument"], events: [])
    ))
    MarkdownViewerAPICommands.register(MarkdownViewerService(app: app, document: document), on: app.commands)
    app.menus = [AppMenu("File", [.emit("Open…", shortcut: "cmd+o", event: "menu:open")])]

    Task {
        while (try? await Task.sleep(for: .milliseconds(500))) != nil {
            if let changed = await document.reloadIfChanged() { app.emit(DocumentChanged(document: changed)) }
        }
    }
    app.run()
}
