//
//  WasmFrontend.swift
//  WingsCLI
//
//  Builds a Swift frontend (ElementaryUI + WingsClient) to WebAssembly into the folder the host serves:
//  the same steps as Scripts/build-elementary-example.sh, for `wings dev` and `wings build`.
//

import Foundation

public enum WasmFrontend {
    /// The swift.org toolchain new Swift projects pin (.swift-version) and its SDK for WebAssembly.
    public static let swiftVersion = "6.4.3"
    static let sdkURL = "https://download.swift.org/swift-6.4.3-release/wasm-sdk/swift-6.4.3-RELEASE/swift-6.4.3-RELEASE_wasm.artifactbundle.tar.gz"
    static let sdkChecksum = "5f24408dc9737ce4cb23b7e3ed4306cabfa02cc02f22ab260b14579b955d4b12"

    /// The toolchain version a project asks for (`.swift-version`, else the default).
    static func version(root: URL) -> String {
        (try? String(contentsOf: root.appending(path: ".swift-version"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? swiftVersion
    }

    /// Why Swift frontends can't be built on this system, else `nil`. On Windows the Swift driver loses the
    /// backslashes of all paths once it passes the linker's arguments in a response file, which any frontend
    /// with more than a few files needs. Remove once the fixed Swift is the minimum.
    static func unsupportedHost(windows: Bool = HostSystem.isWindows) -> String? {
        windows
            ? "Swift frontends can't be built on Windows yet: linking WebAssembly fails in the Swift toolchain. "
                + "Build on macOS or Linux, or use a JavaScript frontend (wings new <Name>)."
            : nil
    }

    /// Checks swiftly, the toolchain and the SDK; explains how to install what's missing.
    static func checkToolchain(root: URL) throws -> String {
        if let message = unsupportedHost() { throw CLIError(message) }
        let version = version(root: root)
        let sdk = "swift-\(version)-RELEASE_wasm"
        guard (try? run(["swiftly", "--version"], in: root, capture: true).status) == 0 else {
            throw CLIError("Swift frontends need swiftly (https://www.swift.org/swiftly/): brew install swiftly && swiftly init")
        }
        let installed = try run(["swiftly", "run", "swift", "--version"], in: root, capture: true).output
        guard installed.contains("swift-\(version)-RELEASE") else {
            throw CLIError("Swift \(version) (swift.org) is missing: swiftly install \(version)")
        }
        let sdks = try run(["swiftly", "run", "swift", "sdk", "list"], in: root, capture: true).output
        guard sdks.split(separator: "\n").contains(where: { $0 == sdk }) else {
            let install = version == swiftVersion
                ? "swiftly run swift sdk install \(sdkURL) --checksum \(sdkChecksum)"
                : "see https://www.swift.org/documentation/articles/wasm-getting-started.html for Swift \(version)"
            throw CLIError("The Swift SDK for WebAssembly (\(sdk)) is missing: \(install)")
        }
        return sdk
    }

    /// Builds the frontend into `<frontend.path>/app`. `optimize: false` skips wasm-opt (dev loop).
    /// `showProgress` passes the build's output on while it runs: a first build takes minutes.
    public static func build(root: URL, config: ProjectConfig, optimize: Bool, showProgress: Bool = false) throws {
        guard let packagePath = config.frontend.package else {
            throw CLIError("wings.json: frontend.package is missing (the Swift package of the frontend).")
        }
        let sdk = try checkToolchain(root: root)
        let package = root.appending(path: packagePath)
        let final = root.appending(path: config.frontend.path).appending(path: "app")
        let staging = final.deletingLastPathComponent().appending(path: "app.new")
        try? FileManager.default.removeItem(at: staging)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        var arguments = ["swiftly", "run", "swift", "package", "--swift-sdk", sdk,
                         "--allow-writing-to-directory", staging.path, "js", "-c", "release", "--output", staging.path]
        if let product = config.frontend.product { arguments += ["--product", product] }
        if !optimize { arguments.append("--no-optimize") }
        let result = try run(arguments, in: package, capture: true, echo: showProgress)
        guard result.status == 0 else { throw CLIError("frontend build failed:\n" + errorSummary(of: result.output)) }
        try vendorWASIShim(in: staging)
        try? FileManager.default.removeItem(at: final)
        try FileManager.default.moveItem(at: staging, to: final)
    }

    /// The compiler's error lines, or the end of the output if there are none.
    static func errorSummary(of output: String) -> String {
        let errors = output.split(whereSeparator: \.isNewline).filter { $0.contains("error:") }.prefix(12)
        return errors.isEmpty ? String(output.suffix(2000)) : errors.joined(separator: "\n")
    }

    /// Same path as `DevBuildError.path` in Wings. The next successful build replaces `app/`, and with it this file.
    static let buildErrorPath = "app/.build-error.txt"

    static func writeBuildError(_ message: String, to frontend: URL) throws {
        let file = frontend.appending(path: buildErrorPath)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(message.utf8).write(to: file)
    }

    /// PackageToJS imports its WASI shim by npm name, which a page can't resolve without a bundler (and a
    /// CDN would break the CSP), so the shim ships next to the app and the import points at it.
    static func vendorWASIShim(in out: URL) throws {
        struct Manifest: Decodable { var dependencies: [String: String] }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: out.appending(path: "package.json")))
        guard let version = manifest.dependencies["@bjorn3/browser_wasi_shim"] else {
            throw CLIError("PackageToJS output no longer depends on @bjorn3/browser_wasi_shim; the CLI needs an update.")
        }
        let temp = FileManager.default.temporaryDirectory.appending(path: "wings-shim-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard try run(["npm", "pack", "@bjorn3/browser_wasi_shim@\(version)", "--silent"], in: temp, capture: true).status == 0,
              let tarball = try FileManager.default.contentsOfDirectory(atPath: temp.path).first(where: { $0.hasSuffix(".tgz") }),
              try run(["tar", "xzf", tarball], in: temp, capture: true).status == 0 else {
            throw CLIError("couldn't fetch the WASI shim with npm (needs network and npm).")
        }
        let vendor = out.appending(path: "vendor/browser_wasi_shim")
        try FileManager.default.createDirectory(at: vendor, withIntermediateDirectories: true)
        let package = temp.appending(path: "package")
        for file in try FileManager.default.contentsOfDirectory(atPath: package.appending(path: "dist").path) where file.hasSuffix(".js") {
            try FileManager.default.copyItem(at: package.appending(path: "dist/\(file)"), to: vendor.appending(path: file))
        }
        for file in try FileManager.default.contentsOfDirectory(atPath: package.path) where file.hasPrefix("LICENSE") {
            try FileManager.default.copyItem(at: package.appending(path: file), to: vendor.appending(path: file))
        }
        let browser = out.appending(path: "platforms/browser.js")
        let source = try String(contentsOf: browser, encoding: .utf8)
        let patched = source.replacingOccurrences(of: "from '@bjorn3/browser_wasi_shim'", with: "from '../vendor/browser_wasi_shim/index.js'")
        guard patched != source else {
            throw CLIError("couldn't point PackageToJS's WASI shim import at the vendored copy; the CLI needs an update.")
        }
        try patched.write(to: browser, atomically: true, encoding: .utf8)
        // Only what the browser loads.
        for name in try FileManager.default.contentsOfDirectory(atPath: out.path) where name.hasSuffix(".d.ts") || name == "package.json" {
            try FileManager.default.removeItem(at: out.appending(path: name))
        }
        let platforms = out.appending(path: "platforms")
        for name in try FileManager.default.contentsOfDirectory(atPath: platforms.path) where name.hasSuffix(".d.ts") || name == "node.js" {
            try FileManager.default.removeItem(at: platforms.appending(path: name))
        }
    }
}
