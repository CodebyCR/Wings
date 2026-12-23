//
//  SwiftBuildSystem.swift
//  WingsCLI
//
//  Workaround for swiftlang/swift-build#2120 (#78): on Windows, SwiftPM's default build system only looks
//  at the newest Visual Studio instance. If that one has no C++ tools (SQL Server Management Studio), no C
//  target finds the system headers. SwiftPM's previous build system does not have the problem.
//  Remove once the fixed Swift is the minimum.
//

import Foundation

enum SwiftBuildSystem {
    /// Extra arguments for `swift build`: empty unless this machine is affected.
    static let arguments: [String] = {
        guard HostSystem.isWindows, let json = vswhereOutput(), isAffected(vswhere: json, hasMSVC: hasMSVC) else {
            return []
        }
        print("note: the newest Visual Studio instance has no C++ tools; building with --build-system native (swiftlang/swift-build#2120)")
        return ["--build-system", "native"]
    }()

    private struct Instance: Decodable {
        var installationPath: String
        var installationVersion: String
    }

    /// Affected: the instance with the highest version has no MSVC although an older one has.
    static func isAffected(vswhere json: Data, hasMSVC: (String) -> Bool) -> Bool {
        guard let instances = try? JSONDecoder().decode([Instance].self, from: json),
              let newest = instances.max(by: {
                  $0.installationVersion.compare($1.installationVersion, options: .numeric) == .orderedAscending
              })
        else { return false }
        return !hasMSVC(newest.installationPath) && instances.contains { hasMSVC($0.installationPath) }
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
