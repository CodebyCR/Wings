//
//  FolderWatcher.swift
//  Wings
//
//  Dev mode for frontends that are built into a folder (Swift → Wasm, or plain files): the host serves
//  the folder directly and reloads the page when its contents change. Polling keeps it simple and
//  platform independent; it only runs in debug builds with `WINGS_DEV_FRONTEND`.
//

import Foundation

/// Which files a folder contains and when each last changed.
public struct FolderSnapshot: Equatable, Sendable {
    public var files: [String: FileState]

    public struct FileState: Equatable, Sendable {
        public var modified: Date
        public var size: Int
    }

    /// Reads every regular file below `root` (hidden files and folders included, symlinks not followed).
    public static func take(_ root: URL) -> FolderSnapshot {
        var files: [String: FileState] = [:]
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        let rootPath = root.standardizedFileURL.path
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else {
            return FolderSnapshot(files: [:])
        }
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let path = String(url.standardizedFileURL.path.dropFirst(rootPath.count))
            files[path] = FileState(modified: values.contentModificationDate ?? .distantPast, size: values.fileSize ?? 0)
        }
        return FolderSnapshot(files: files)
    }
}

/// Calls `onChange` once a folder has changed and then stayed unchanged for `settle` (so a rebuild that
/// writes many files triggers one reload, after it finished).
public final class FolderWatcher: @unchecked Sendable {
    public let root: URL
    private let interval: Duration
    private let settle: Duration
    private let onChange: @Sendable () async -> Void
    private var task: Task<Void, Never>?

    public init(
        root: URL, interval: Duration = .milliseconds(150), settle: Duration = .milliseconds(300),
        onChange: @escaping @Sendable () async -> Void
    ) {
        self.root = root
        self.interval = interval
        self.settle = settle
        self.onChange = onChange
    }

    public func start() {
        guard task == nil else { return }
        let root = root, interval = interval, settle = settle, onChange = onChange
        task = Task.detached(priority: .utility) {
            var known = FolderSnapshot.take(root)
            var changedAt: ContinuousClock.Instant?
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                let current = FolderSnapshot.take(root)
                let now = ContinuousClock.now
                if current != known {
                    known = current
                    changedAt = now
                } else if let since = changedAt, now - since >= settle {
                    changedAt = nil
                    await onChange()
                }
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
    }

    deinit {
        task?.cancel()
    }
}
