//
//  FileScope.swift
//  Wings
//
//  Which files pages may touch: folders the app names, plus files and folders the user picked in a dialog.
//  Platform independent; every path from a page goes through `resolve`.
//

import Foundation

public enum FileAccess: Sendable, Equatable {
    case read
    case readWrite
}

/// The files and folders the file system plugin may use.
final class FileScope: @unchecked Sendable {
    private struct Grant {
        /// Symlink-free.
        var url: URL
        var access: FileAccess
        /// The folder and everything in it; else exactly this file.
        var isFolder: Bool
    }

    private let lock = NSLock()
    private var named: [String: URL] = [:]
    private var grants: [Grant] = []

    /// Names a folder: pages reach it as `$name/…`.
    func addFolder(_ name: String, at url: URL, access: FileAccess) {
        precondition(!name.isEmpty && !name.contains { "/\\:$".contains($0) }, "Invalid folder name '\(name)'.")
        guard let real = Self.canonical(url) else { preconditionFailure("Folder '\(name)' can't be resolved: \(url.path)") }
        lock.withLock {
            named[name] = real
            grants.append(Grant(url: real, access: access, isFolder: true))
        }
    }

    /// Opens what the user picked in a dialog, until the app quits.
    func grant(_ url: URL, access: FileAccess, isFolder: Bool) {
        guard let real = Self.canonical(url) else { return }
        lock.withLock {
            if !grants.contains(where: { $0.url.path == real.path && $0.access == access && $0.isFolder == isFolder }) {
                grants.append(Grant(url: real, access: access, isFolder: isFolder))
            }
        }
    }

    enum Target {
        /// What is at the path, symlinks followed (read, write, list).
        case contents
        /// The entry itself (remove, rename): a symlink, not what it points to. Never a granted folder's root.
        case entry
    }

    /// The file behind a page's path (`$name/…` or absolute), or `forbidden_path`. The checked, symlink-free
    /// URL is what must be used afterwards. (Another program swapping in a symlink in between isn't covered.)
    func resolve(_ path: String, for access: FileAccess, target: Target = .contents) throws(CommandError) -> URL {
        let refusal = CommandError(code: "forbidden_path", message: "'\(path)' is outside of what this app opened for its pages.")
        guard let url = expand(path) else { throw refusal }
        let real: URL?
        switch target {
        case .contents: real = Self.canonical(url)
        case .entry: real = Self.canonical(url.deletingLastPathComponent())?.appending(path: url.lastPathComponent)
        }
        guard let real else { throw refusal }
        let allowed = lock.withLock { grants }.contains { grant in
            guard access == .read || grant.access == .readWrite else { return false }
            let root = Self.components(grant.url), candidate = Self.components(real)
            if candidate == root { return !(grant.isFolder && target == .entry) }
            return grant.isFolder && candidate.starts(with: root)
        }
        guard allowed else { throw refusal }
        return real
    }

    /// The URL a page's path names, unchecked; nil if it isn't a path pages may write (`..`, relative, NUL).
    func expand(_ path: String) -> URL? {
        #if os(Windows)
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        #else
        let normalized = path
        #endif
        guard !normalized.contains("\0"), !normalized.split(separator: "/").contains("..") else { return nil }
        if normalized.hasPrefix("$") {
            let parts = normalized.dropFirst().split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            guard let name = parts.first, let folder = lock.withLock({ named[String(name)] }) else { return nil }
            let rest = parts.count > 1 ? String(parts[1]) : ""
            #if os(Windows)
            guard !rest.contains(":") else { return nil } // drives, alternate data streams
            #endif
            return rest.allSatisfy { $0 == "/" } ? folder : folder.appending(path: rest)
        }
        #if os(Windows)
        guard let letter = normalized.first, letter.isASCII, letter.isLetter, normalized.dropFirst().hasPrefix(":/"),
              !normalized.dropFirst(2).contains(":") else { return nil }
        #else
        guard normalized.hasPrefix("/") else { return nil }
        #endif
        return URL(fileURLWithPath: normalized)
    }

    private static func components(_ url: URL) -> [String] {
        url.pathComponents.filter { $0 != "/" }
    }

    /// `url` without symlinks. The end of the path may not exist yet; nil for broken links.
    static func canonical(_ url: URL) -> URL? {
        var existing = url.standardizedFileURL
        var missing: [String] = []
        // attributesOfItem doesn't follow a link at the end, so a broken link counts as existing.
        while (try? FileManager.default.attributesOfItem(atPath: existing.path)) == nil {
            let parent = existing.deletingLastPathComponent()
            guard parent.path != existing.path else { return nil }
            missing.append(existing.lastPathComponent)
            existing = parent
        }
        #if os(Windows)
        var real = existing.resolvingSymlinksInPath()
        #else
        guard let resolved = realpath(existing.path, nil) else { return nil }
        defer { free(resolved) }
        var real = URL(fileURLWithPath: String(cString: resolved))
        #endif
        for name in missing.reversed() { real.append(path: name) }
        return real
    }
}

extension URL {
    /// The path as the system writes it (`C:\Users\…` on Windows).
    var nativePath: String {
        #if os(Windows)
        withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } } ?? path
        #else
        path
        #endif
    }
}
