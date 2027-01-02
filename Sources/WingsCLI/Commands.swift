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

    /// Release build: types (JS) or the optimized Wasm frontend (Swift), then the host app. With
    /// `release: false` a debug build (frontend without wasm-opt), e.g. for page tests with `swift run`.
    /// On Windows WebView2Loader.dll is put next to the executable.
    public static func build(root: URL, config: ProjectConfig, release: Bool = true) throws {
        try types(root: root, config: config)
        if config.frontend.kind == "swift" {
            print("building the frontend (WebAssembly\(release ? ", optimized" : "")) …")
            try WasmFrontend.build(root: root, config: config, optimize: release)
        }
        print("building \(config.app) (\(release ? "release" : "debug")) …")
        guard try runSwiftBuild(release: release, ["--product", config.app], in: root).status == 0 else {
            throw CLIError("swift build failed")
        }
        let bin = try binPath(root: root, release: release)
        try WebView2Loader.install(into: bin)
        let product = HostSystem.nativePath(bin.appending(path: HostSystem.executableName(config.app)))
        print("built \(product)\(release ? " – `wings bundle` makes \(HostSystem.isWindows ? "a folder to ship" : "a signed .app") of it" : "")")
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
        HostSystem.onInterrupt { app?.terminate() }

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
        if let message = WasmFrontend.unsupportedHost() { throw CLIError(message) }
        let started = Date()
        let app = root.appending(path: config.frontend.path).appending(path: "app/index.js")
        let firstBuild = !FileManager.default.fileExists(atPath: app.path)
        if firstBuild {
            print("wings dev: first build of the Swift frontend – this takes a few minutes (swift-syntax, ElementaryUI for Wasm) …")
        }
        do {
            try WasmFrontend.build(root: root, config: config, optimize: false, showProgress: firstBuild)
            print("wings dev: frontend built (\(Int(Date().timeIntervalSince(started) * 1000)) ms)")
        } catch let error as CLIError where error.description.hasPrefix("frontend build failed") {
            print("wings dev: \(error.description)")
            // The running app shows it over the page (Wings: DevBuildError).
            try? WasmFrontend.writeBuildError(error.description, to: root.appending(path: config.frontend.path))
        }
    }

    private static func buildAndStart(root: URL, config: ProjectConfig, frontend: URL) throws -> Process? {
        let started = Date()
        guard try runSwiftBuild(release: false, ["--product", config.app], in: root).status == 0 else { return nil }
        let bin = try binPath(root: root, release: false)
        try WebView2Loader.install(into: bin)
        let process = Process()
        process.executableURL = bin.appending(path: HostSystem.executableName(config.app))
        process.environment = ProcessInfo.processInfo.environment.merging(["WINGS_DEV_FRONTEND": HostSystem.nativePath(frontend)]) { $1 }
        try process.run()
        print("wings dev: \(config.app) started (\(Int(Date().timeIntervalSince(started) * 1000)) ms build)")
        return process
    }

    /// `swift build` for the host app. Build and `--show-bin-path` need the same build system: their
    /// output folders differ.
    private static func runSwiftBuild(
        release: Bool, _ arguments: [String], in root: URL, capture: Bool = false
    ) throws -> (status: Int32, output: String) {
        let workaround = SwiftBuildSystem.workaround
        return try run(
            ["swift", "build"] + workaround.arguments + (release ? ["-c", "release"] : []) + arguments,
            in: root, environment: workaround.environment, capture: capture
        )
    }

    /// SwiftPM's output folder for the configuration.
    static func binPath(root: URL, release: Bool) throws -> URL {
        let output = try runSwiftBuild(release: release, ["--show-bin-path"], in: root, capture: true).output
        // The path is the last line (SwiftPM may print notes before it).
        let path = output.split(whereSeparator: \.isNewline).last.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}
