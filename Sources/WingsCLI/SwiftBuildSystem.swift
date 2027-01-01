//
//  SwiftBuildSystem.swift
//  WingsCLI
//
//  Workaround for swiftlang/swift-build#2120 (#78): on Windows, SwiftPM's default build system only looks
//  at the newest Visual Studio instance. If that one has no C++ tools (SQL Server Management Studio), no C
//  target finds the system headers. SwiftPM's previous build system does not have the problem, but it
//  needs the Visual Studio environment, which the CLI loads itself outside of a Developer Command Prompt.
//  Remove once the fixed Swift is the minimum.
//

import Foundation

enum SwiftBuildSystem {
    /// What `swift build` needs on this machine: nothing unless it is affected.
    struct Workaround {
        var arguments: [String] = []
        /// Variables of the Visual Studio environment that this process does not have.
        var environment: [String: String] = [:]
    }

    static let workaround: Workaround = {
        guard HostSystem.isWindows, let json = vswhereOutput(),
              let installation = fallbackInstallation(vswhere: json, hasMSVC: hasMSVC)
        else { return Workaround() }
        print("note: the newest Visual Studio instance has no C++ tools; building with --build-system native (swiftlang/swift-build#2120)")
        var workaround = Workaround(arguments: ["--build-system", "native"])
        let current = ProcessInfo.processInfo.environment
        // Set in a Developer Command Prompt: keep what the user chose.
        if !current.keys.contains(where: { $0.caseInsensitiveCompare("VCToolsInstallDir") == .orderedSame }) {
            if let environment = visualStudioEnvironment(installation, current: current) {
                workaround.environment = environment
            } else {
                print("warning: could not load the Visual Studio environment of \(installation); run wings from its Native Tools Command Prompt")
            }
        }
        return workaround
    }()

    private struct Instance: Decodable {
        var installationPath: String
        var installationVersion: String
    }

    /// Affected: the instance with the highest version has no MSVC although an older one has. Returns the
    /// newest of those that have it, else `nil`.
    static func fallbackInstallation(vswhere json: Data, hasMSVC: (String) -> Bool) -> String? {
        guard let instances = try? JSONDecoder().decode([Instance].self, from: json) else { return nil }
        let newestFirst = instances.sorted {
            $0.installationVersion.compare($1.installationVersion, options: .numeric) == .orderedDescending
        }
        guard let newest = newestFirst.first, !hasMSVC(newest.installationPath) else { return nil }
        return newestFirst.first { hasMSVC($0.installationPath) }?.installationPath
    }

    /// What `vcvars64.bat` (`vcvarsarm64.bat`) of the installation changes, read from `set` after calling it.
    private static func visualStudioEnvironment(_ installation: String, current: [String: String]) -> [String: String]? {
        let arm = current["PROCESSOR_ARCHITECTURE"]?.uppercased() == "ARM64"
        let script = installation + "\\VC\\Auxiliary\\Build\\" + (arm ? "vcvarsarm64.bat" : "vcvars64.bat")
        guard FileManager.default.fileExists(atPath: script) else { return nil }
        // A batch file of our own: quoting a path with spaces on cmd.exe's command line is fragile.
        // UTF-8 code page, so that `set` keeps non-ASCII characters (user names).
        let wrapper = FileManager.default.temporaryDirectory.appending(path: "wings-vcvars-\(UUID().uuidString).bat")
        defer { try? FileManager.default.removeItem(at: wrapper) }
        let lines = ["@echo off", "chcp 65001 >nul", "call \"\(script)\" >nul 2>&1", "if errorlevel 1 exit /b 1", "set", ""]
        guard (try? lines.joined(separator: "\r\n").write(to: wrapper, atomically: true, encoding: .utf8)) != nil,
              let result = try? run(
                  ["cmd.exe", "/d", "/c", HostSystem.nativePath(wrapper)],
                  in: FileManager.default.temporaryDirectory, capture: true
              ), result.status == 0
        else { return nil }
        return changedVariables(setOutput: result.output, current: current)
    }

    /// `NAME=value` lines that differ from `current` (Windows compares names case-insensitively).
    static func changedVariables(setOutput: String, current: [String: String]) -> [String: String] {
        let known = Dictionary(current.map { ($0.key.uppercased(), $0.value) }) { first, _ in first }
        var changed: [String: String] = [:]
        for line in setOutput.split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "="), equals != line.startIndex else { continue }
            let name = String(line[..<equals])
            let value = String(line[line.index(after: equals)...])
            if known[name.uppercased()] != value { changed[name] = value }
        }
        return changed
    }

    private static func hasMSVC(_ installationPath: String) -> Bool {
        FileManager.default.fileExists(atPath: installationPath + "\\VC\\Tools\\MSVC")
    }

    /// The same query as Swift Build's: `vswhere` from `PATH`, else from its fixed location.
    private static func vswhereOutput() -> Data? {
        let environment = ProcessInfo.processInfo.environment
        var program = HostSystem.findExecutable("vswhere", environment: environment)
        if program == nil,
           let programFiles = environment.first(where: { $0.key.caseInsensitiveCompare("ProgramFiles(x86)") == .orderedSame })?.value {
            let fixed = programFiles + "\\Microsoft Visual Studio\\Installer\\vswhere.exe"
            if FileManager.default.fileExists(atPath: fixed) { program = URL(fileURLWithPath: fixed) }
        }
        guard let program else { return nil }
        let result = try? run(
            [HostSystem.nativePath(program), "-products", "*", "-legacy", "-prerelease", "-format", "json", "-utf8"],
            in: FileManager.default.temporaryDirectory, capture: true
        )
        guard let result, result.status == 0 else { return nil }
        return Data(result.output.utf8)
    }
}
