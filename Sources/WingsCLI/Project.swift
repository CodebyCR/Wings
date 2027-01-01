//
//  Project.swift
//  WingsCLI
//
//  `wings.json` at a project's root says where things are; every command reads it.
//

import Foundation

public struct ProjectConfig: Codable, Equatable, Sendable {
    public struct Frontend: Codable, Equatable, Sendable {
        /// `js` (files served as written) or `swift` (built to WebAssembly).
        public var kind: String
        /// Folder the host serves (relative to the project root).
        public var path: String
        /// Swift frontends: the package that is built to WebAssembly, and its executable product.
        public var package: String?
        public var product: String?

        public init(kind: String, path: String, package: String? = nil, product: String? = nil) {
            self.kind = kind
            self.path = path
            self.package = package
            self.product = product
        }
    }

    /// Executable target of the host app.
    public var app: String
    /// Shared module with the @WingsAPI protocols and event types (relative path to its sources).
    public var shared: String
    public var frontend: Frontend
    /// Where `wings types` writes wings.d.ts (JavaScript frontends; Swift frontends use the shared module).
    public var types: String?
    /// Settings for `wings bundle` (Info.plist, icon, signing).
    public var bundle: BundleSettings?

    public static let fileName = "wings.json"

    public static func load(from root: URL) throws -> ProjectConfig {
        let url = root.appending(path: fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CLIError("No \(fileName) in \(root.path). Run this inside a Wings project (wings new creates one).")
        }
        do {
            return try JSONDecoder().decode(ProjectConfig.self, from: Data(contentsOf: url))
        } catch {
            throw CLIError("\(fileName) is invalid: \(error)")
        }
    }

    public func write(to root: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try (encoder.encode(self) + Data("\n".utf8)).write(to: root.appending(path: Self.fileName))
    }
}

public struct CLIError: Error, CustomStringConvertible {
    public var description: String
    public init(_ description: String) { self.description = description }
}

/// Runs a program and waits; output goes to this terminal unless captured. `echo` shows captured output, too.
@discardableResult
func run(
    _ arguments: [String], in directory: URL, environment: [String: String] = [:], capture: Bool = false, echo: Bool = false
) throws -> (status: Int32, output: String) {
    let process = Process()
    let fullEnvironment = HostSystem.merge(ProcessInfo.processInfo.environment, with: environment)
    if HostSystem.isWindows {
        // No /usr/bin/env: find the program ourselves. CreateProcess runs .cmd files (npm) via cmd.exe.
        guard let name = arguments.first, let program = HostSystem.findExecutable(name, environment: fullEnvironment) else {
            throw CLIError("\(arguments.first ?? "") not found (searched PATH)")
        }
        process.executableURL = program
        process.arguments = Array(arguments.dropFirst())
    } else {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
    }
    process.currentDirectoryURL = directory
    process.environment = fullEnvironment
    let pipe = Pipe()
    if capture {
        process.standardOutput = pipe
        process.standardError = pipe
    }
    try process.run()
    var data = Data()
    if capture {
        while case let chunk = pipe.fileHandleForReading.availableData, !chunk.isEmpty {
            data += chunk
            if echo { FileHandle.standardOutput.write(chunk) }
        }
    }
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}

/// Which files below a folder exist and when they last changed (for `wings dev`).
struct SourceSnapshot: Equatable {
    var files: [String: Date]

    static func take(_ roots: [URL], extensions: Set<String>? = nil, excluding excluded: [URL] = []) -> SourceSnapshot {
        var files: [String: Date] = [:]
        let excludedPaths = excluded.map { $0.standardizedFileURL.path + "/" }
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]
            ) else { continue }
            for case let url as URL in enumerator {
                let path = url.standardizedFileURL.path
                if excludedPaths.contains(where: { path.hasPrefix($0) }) { continue }
                if let extensions, !extensions.contains(url.pathExtension) { continue }
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
                guard values?.isRegularFile == true else { continue }
                files[path] = values?.contentModificationDate ?? .distantPast
            }
        }
        return SourceSnapshot(files: files)
    }
}
