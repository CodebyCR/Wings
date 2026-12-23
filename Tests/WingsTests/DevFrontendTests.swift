import Foundation
import Testing
@testable import Wings

@Suite("Dev frontend (live reload)")
struct DevFrontendTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wings-dev-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "app"), withIntermediateDirectories: true)
        try Data("<h1>1</h1>".utf8).write(to: folder.appending(path: "index.html"))
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func increment() { lock.withLock { value += 1 } }
        var count: Int { lock.withLock { value } }
    }

    func waitUntil(_ condition: () -> Bool, timeout: Duration = .seconds(3)) async throws {
        let end = ContinuousClock.now + timeout
        while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func snapshotsSeeNewChangedAndRemovedFiles() throws {
        let before = FolderSnapshot.take(folder)
        #expect(before.files.keys.sorted() == ["/index.html"])
        try Data("x".utf8).write(to: folder.appending(path: "app/new.js"))
        #expect(FolderSnapshot.take(folder) != before)
        try FileManager.default.removeItem(at: folder.appending(path: "app/new.js"))
        #expect(FolderSnapshot.take(folder) == before)
        try Data("<h1>22</h1>".utf8).write(to: folder.appending(path: "index.html")) // size changes
        #expect(FolderSnapshot.take(folder) != before)
    }

    @Test func burstsOfChangesTriggerOneReloadAfterTheySettle() async throws {
        let reloads = Counter()
        // settle (1 s) is far above the gaps between writes (30 ms), so slow CI runners can't split the burst.
        let watcher = FolderWatcher(root: folder, interval: .milliseconds(20), settle: .seconds(1)) {
            reloads.increment()
        }
        watcher.start()
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(60))

        // A rebuild writes several files in quick succession (and swaps a folder).
        for i in 0..<5 {
            try Data("v\(i)".utf8).write(to: folder.appending(path: "app/file\(i).js"))
            try await Task.sleep(for: .milliseconds(30))
        }
        try await waitUntil({ reloads.count >= 1 }, timeout: .seconds(5))
        try await Task.sleep(for: .milliseconds(500))
        #expect(reloads.count == 1)

        try Data("<h1>3</h1>".utf8).write(to: folder.appending(path: "index.html"))
        try await waitUntil({ reloads.count >= 2 }, timeout: .seconds(5))
        #expect(reloads.count == 2)
    }

    @Test func nothingHappensWithoutChanges() async throws {
        let reloads = Counter()
        let watcher = FolderWatcher(root: folder, interval: .milliseconds(20), settle: .milliseconds(50)) { reloads.increment() }
        watcher.start()
        try await Task.sleep(for: .milliseconds(300))
        watcher.stop()
        #expect(reloads.count == 0)
    }

    @Test func readsTheLastFailedBuild() throws {
        #expect(DevBuildError.read(in: folder) == nil)
        try Data("main.swift:3: error: \"x\" </script>\n".utf8).write(to: folder.appending(path: DevBuildError.path))
        let error = try #require(DevBuildError.read(in: folder))
        #expect(error == "main.swift:3: error: \"x\" </script>")
        #expect(DevBuildError.overlayScript(error).contains(#"main.swift:3: error: \"x\" "#)) // a JSON string, not markup
        // A successful build swaps app/.
        try FileManager.default.removeItem(at: folder.appending(path: "app"))
        #expect(DevBuildError.read(in: folder) == nil)
    }

    @Test func resolvesTheFolderInDebugBuildsOnly() {
        let parent = folder.deletingLastPathComponent()
        let name = folder.lastPathComponent
        #expect(DevServer.resolveFrontend(environment: [:], currentDirectory: parent, isDebugBuild: true) == .bundled)
        // Compared by path: Foundation on Linux adds a trailing "/" to existing folders, macOS doesn't.
        func watched(_ resolution: DevServer.FrontendResolution) -> String? {
            guard case .watched(let url) = resolution else { return nil }
            return url.standardizedFileURL.path.trimmingSuffix("/")
        }
        let expected = folder.standardizedFileURL.path.trimmingSuffix("/")
        #expect(watched(DevServer.resolveFrontend(environment: ["WINGS_DEV_FRONTEND": name], currentDirectory: parent, isDebugBuild: true)) == expected)
        #expect(watched(DevServer.resolveFrontend(environment: ["WINGS_DEV_FRONTEND": folder.path], currentDirectory: URL(fileURLWithPath: "/"), isDebugBuild: true)) == expected)
        guard case .ignored(let release) = DevServer.resolveFrontend(environment: ["WINGS_DEV_FRONTEND": folder.path], isDebugBuild: false) else {
            Issue.record("release builds must ignore it"); return
        }
        #expect(release.contains("debug builds"))
        guard case .ignored(let missing) = DevServer.resolveFrontend(environment: ["WINGS_DEV_FRONTEND": "/no/such/folder"], isDebugBuild: true) else {
            Issue.record("missing folders must be ignored"); return
        }
        #expect(missing.contains("not a folder"))
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        hasSuffix(suffix) && count > suffix.count ? String(dropLast(suffix.count)) : self
    }
}
