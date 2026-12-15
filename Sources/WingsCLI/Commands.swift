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
        guard let typesPath = config.types else {
            if !quiet { print("no \"types\" in wings.json: this project's frontend uses the shared module directly") }
            return []
        }
        let sharedRoot = root.appending(path: config.shared)
        let files = (FileManager.default.enumerator(at: sharedRoot, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension == "swift" }
            .sorted { $0.path < $1.path }
        guard !files.isEmpty else { throw CLIError("No Swift files in \(config.shared) (shared module).") }
        let sources = try files.map { (name: $0.lastPathComponent, text: try String(contentsOf: $0, encoding: .utf8)) }
        let result = TypeScriptGenerator().generate(sources: sources, moduleName: sharedRoot.lastPathComponent)
        let output = root.appending(path: typesPath)
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        let existing = try? String(contentsOf: output, encoding: .utf8)
        if existing != result.typeScript {
            try result.typeScript.write(to: output, atomically: true, encoding: .utf8)
        }
        if !quiet {
            for warning in result.warnings { print("warning: \(warning)") }
            print(existing == result.typeScript ? "\(typesPath) is up to date" : "wrote \(typesPath)")
        }
        return result.warnings
    }

    // MARK: build

    /// Release build: types (JS) or the optimized Wasm frontend (Swift), then the host app.
    public static func build(root: URL, config: ProjectConfig) throws {
        try types(root: root, config: config)
        if config.frontend.kind == "swift" {
            print("building the frontend (WebAssembly, optimized) …")
            try WasmFrontend.build(root: root, config: config, optimize: true)
        }
        print("building \(config.app) (release) …")
        guard try run(["swift", "build", "-c", "release", "--product", config.app], in: root).status == 0 else {
            throw CLIError("swift build failed")
        }
        let bin = try run(["swift", "build", "-c", "release", "--show-bin-path"], in: root, capture: true).output
            .trimmingCharacters(in: .whitespacesAndNewlines)
        print("built \(bin)/\(config.app) – `wings bundle` makes a signed .app of it")
    }

    // MARK: dev

    /// Runs the app with live reload until interrupted:
    /// - frontend files changed → the app reloads the page itself (WINGS_DEV_FRONTEND),
    /// - shared module changed → wings.d.ts is regenerated, the app rebuilt and restarted,
    /// - host sources changed → the app is rebuilt and restarted,
    /// - Swift frontend sources changed → the frontend is rebuilt (no wasm-opt) and the page reloads.
    public static func dev(root: URL, config: ProjectConfig, pollInterval: TimeInterval = 0.4) throws -> Never {
        let frontend = root.appending(path: config.frontend.path)
        let shared = root.appending(path: config.shared)
        let hostSources = root.appending(path: "Sources/\(config.app)")
        let swiftFrontend = config.frontend.kind == "swift"
        let frontendSources = config.frontend.package.map { root.appending(path: $0).appending(path: "Sources") }

        try types(root: root, config: config, quiet: true)
        if swiftFrontend {
            try buildFrontend(root: root, config: config)
        }
        var app = try buildAndStart(root: root, config: config, frontend: frontend)
        installInterruptHandler { app?.terminate() }

        var sharedSnapshot = SourceSnapshot.take([shared], extensions: ["swift"])
        var hostSnapshot = SourceSnapshot.take([hostSources], extensions: ["swift"], excluding: [frontend])
        var frontendSnapshot = SourceSnapshot.take(frontendSources.map { [$0] } ?? [], extensions: ["swift"])
        let watched = [config.shared, "Sources/\(config.app)", swiftFrontend ? config.frontend.package.map { "\($0)/Sources" } : config.frontend.path]
        print("wings dev: watching \(watched.compactMap { $0 }.joined(separator: ", ")) – Ctrl-C to stop")
        while true {
            Thread.sleep(forTimeInterval: pollInterval)
            let sharedNow = SourceSnapshot.take([shared], extensions: ["swift"])
            let hostNow = SourceSnapshot.take([hostSources], extensions: ["swift"], excluding: [frontend])
            let frontendNow = SourceSnapshot.take(frontendSources.map { [$0] } ?? [], extensions: ["swift"])
            if swiftFrontend, frontendNow != frontendSnapshot, sharedNow == sharedSnapshot, hostNow == hostSnapshot {
                Thread.sleep(forTimeInterval: 0.3)
                frontendSnapshot = SourceSnapshot.take(frontendSources.map { [$0] } ?? [], extensions: ["swift"])
                try? buildFrontend(root: root, config: config) // the running app reloads when app/ is swapped
                continue
            }
            guard sharedNow != sharedSnapshot || hostNow != hostSnapshot else { continue }
            Thread.sleep(forTimeInterval: 0.3) // let editors finish writing
            if swiftFrontend {
                frontendSnapshot = SourceSnapshot.take(frontendSources.map { [$0] } ?? [], extensions: ["swift"])
                if sharedNow != sharedSnapshot { try? buildFrontend(root: root, config: config) }
            }
            if sharedNow != sharedSnapshot {
                let warnings = try types(root: root, config: config, quiet: true)
                print("wings dev: shared module changed\(config.types.map { ", \($0) regenerated" } ?? "")\(warnings.isEmpty ? "" : " (\(warnings.count) warnings)")")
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

    /// Dev build of a Swift frontend (no wasm-opt). Errors are printed, not thrown, so the loop keeps going.
    private static func buildFrontend(root: URL, config: ProjectConfig) throws {
        let started = Date()
        let app = root.appending(path: config.frontend.path).appending(path: "app/index.js")
        if !FileManager.default.fileExists(atPath: app.path) {
            print("wings dev: first build of the Swift frontend – this takes a few minutes (swift-syntax, ElementaryUI for Wasm) …")
        }
        do {
            try WasmFrontend.build(root: root, config: config, optimize: false)
            print("wings dev: frontend built (\(Int(Date().timeIntervalSince(started) * 1000)) ms)")
        } catch let error as CLIError where error.description.hasPrefix("frontend build failed") {
            print("wings dev: \(error.description)")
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
        #if os(Windows)
        // No signal sources on Windows; `wings dev` there is untested so far (board card).
        #else
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        source.setEventHandler {
            stop()
            exit(0)
        }
        source.resume()
        interruptSource = source
        #endif
    }
}

#if !os(Windows)
nonisolated(unsafe) private var interruptSource: DispatchSourceSignal?
#endif
