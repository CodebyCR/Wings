//
//  Commands.swift
//  WingsCLI
//
//  wings types / build / dev for a project described by wings.json.
//

import Foundation
import WingsTypeGen

public enum Commands {
    // MARK: types

    /// Writes wings.d.ts from the shared module. Returns the warnings.
    @discardableResult
    public static func types(root: URL, config: ProjectConfig, quiet: Bool = false) throws -> [String] {
        let sharedRoot = root.appending(path: config.shared)
        let files = (FileManager.default.enumerator(at: sharedRoot, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension == "swift" }
            .sorted { $0.path < $1.path }
        guard !files.isEmpty else { throw CLIError("No Swift files in \(config.shared) (shared module).") }
        let sources = try files.map { (name: $0.lastPathComponent, text: try String(contentsOf: $0, encoding: .utf8)) }
        let result = TypeScriptGenerator().generate(sources: sources, moduleName: sharedRoot.lastPathComponent)
        let output = root.appending(path: config.types)
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        let existing = try? String(contentsOf: output, encoding: .utf8)
        if existing != result.typeScript {
            try result.typeScript.write(to: output, atomically: true, encoding: .utf8)
        }
        if !quiet {
            for warning in result.warnings { print("warning: \(warning)") }
            print(existing == result.typeScript ? "\(config.types) is up to date" : "wrote \(config.types)")
        }
        return result.warnings
    }

    // MARK: build

    /// Release build: types, then the host app. Prints where the executable is.
    public static func build(root: URL, config: ProjectConfig) throws {
        try types(root: root, config: config)
        print("building \(config.app) (release) …")
        guard try run(["swift", "build", "-c", "release", "--product", config.app], in: root).status == 0 else {
            throw CLIError("swift build failed")
        }
        let bin = try run(["swift", "build", "-c", "release", "--show-bin-path"], in: root, capture: true).output
            .trimmingCharacters(in: .whitespacesAndNewlines)
        print("built \(bin)/\(config.app)")
        print("(an .app bundle comes with wings bundle, #14)")
    }

    // MARK: dev

    /// Runs the app with live reload until interrupted:
    /// - frontend files changed → the app reloads the page itself (WINGS_DEV_FRONTEND),
    /// - shared module changed → wings.d.ts is regenerated, the app rebuilt and restarted,
    /// - host sources changed → the app is rebuilt and restarted.
    public static func dev(root: URL, config: ProjectConfig, pollInterval: TimeInterval = 0.4) throws -> Never {
        let frontend = root.appending(path: config.frontend.path)
        let shared = root.appending(path: config.shared)
        let hostSources = root.appending(path: "Sources/\(config.app)")

        try types(root: root, config: config, quiet: true)
        var app = try buildAndStart(root: root, config: config, frontend: frontend)
        installInterruptHandler { app?.terminate() }

        var sharedSnapshot = SourceSnapshot.take([shared], extensions: ["swift"])
        var hostSnapshot = SourceSnapshot.take([hostSources], extensions: ["swift"], excluding: [frontend])
        print("wings dev: watching \(config.shared), Sources/\(config.app) and \(config.frontend.path) – Ctrl-C to stop")
        while true {
            Thread.sleep(forTimeInterval: pollInterval)
            let sharedNow = SourceSnapshot.take([shared], extensions: ["swift"])
            let hostNow = SourceSnapshot.take([hostSources], extensions: ["swift"], excluding: [frontend])
            guard sharedNow != sharedSnapshot || hostNow != hostSnapshot else { continue }
            Thread.sleep(forTimeInterval: 0.3) // let editors finish writing
            if sharedNow != sharedSnapshot {
                let warnings = try types(root: root, config: config, quiet: true)
                print("wings dev: shared module changed, \(config.types) regenerated\(warnings.isEmpty ? "" : " (\(warnings.count) warnings)")")
            } else {
                print("wings dev: host changed")
            }
            sharedSnapshot = SourceSnapshot.take([shared], extensions: ["swift"])
            hostSnapshot = SourceSnapshot.take([hostSources], extensions: ["swift"], excluding: [frontend])
            app?.terminate()
            app?.waitUntilExit()
            app = try? buildAndStart(root: root, config: config, frontend: frontend)
            if app == nil { print("wings dev: build failed – fix it and save again") }
        }
    }

    private static func buildAndStart(root: URL, config: ProjectConfig, frontend: URL) throws -> Process? {
        let started = Date()
        guard try run(["swift", "build", "--product", config.app], in: root).status == 0 else { return nil }
        let bin = try run(["swift", "build", "--show-bin-path"], in: root, capture: true).output
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: bin).appending(path: config.app)
        process.environment = ProcessInfo.processInfo.environment.merging(["WINGS_DEV_FRONTEND": frontend.path]) { $1 }
        try process.run()
        print("wings dev: \(config.app) started (\(Int(Date().timeIntervalSince(started) * 1000)) ms build)")
        return process
    }

    /// Ctrl-C ends the app too. The watch loop blocks the main thread, so the signal is handled on a
    /// background queue.
    private static func installInterruptHandler(_ stop: @escaping () -> Void) {
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        source.setEventHandler {
            stop()
            exit(0)
        }
        source.resume()
        interruptSource = source
    }
}

nonisolated(unsafe) private var interruptSource: DispatchSourceSignal?
