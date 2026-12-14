// Tauri's files_transfer: a command reads ~/.tauri_3mb.json and returns the raw bytes (here over
// wings://ipc, like Tauri's ipc::Response), then the page asks the app to quit.
import Foundation
import Wings

struct ShouldClose: Codable, Sendable {
    var exitCode: Int32
}

MainActor.assumeIsolated {
    let app = WingsApp(frontend: Bundle.module.url(forResource: "web", withExtension: nil)!, options: WindowOptions(title: "Welcome to Wings!"))
    app.commands.registerBinary("read_file") { (_: BinaryPayload) in
        // Like Tauri (BaseDirectory::Home): $HOME first. homeDirectoryForCurrentUser ignores $HOME.
        let home = ProcessInfo.processInfo.environment["HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser
        let path = home.appending(path: ".tauri_3mb.json")
        return BinaryPayload(try Data(contentsOf: path), contentType: "application/json")
    }
    app.commands.register("app_should_close") { (arguments: ShouldClose) -> NoOutput in exit(arguments.exitCode) }
    app.run()
}
