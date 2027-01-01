//
//  HostSystem.swift
//  WingsCLI
//
//  What differs between the systems the CLI runs on (macOS, Linux, Windows): finding programs,
//  executable names, native paths and Ctrl-C.
//

import Foundation
#if os(Windows)
import WinSDK
#endif

enum HostSystem {
    #if os(Windows)
    static let isWindows = true
    #else
    static let isWindows = false
    #endif

    /// File name of an executable product: `App.exe` on Windows, `App` elsewhere.
    static func executableName(_ product: String, windows: Bool = isWindows) -> String {
        windows ? "\(product).exe" : product
    }

    /// The path as the system writes it (`C:\Users\…` on Windows), for environment variables,
    /// arguments of other programs and generated files.
    static func nativePath(_ url: URL) -> String {
        #if os(Windows)
        url.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } } ?? url.path
        #else
        url.path
        #endif
    }

    /// `base` with `overrides`. Windows compares variable names case-insensitively: `PATH` replaces `Path`.
    static func merge(
        _ base: [String: String], with overrides: [String: String], windows: Bool = isWindows
    ) -> [String: String] {
        var result = base
        for (name, value) in overrides {
            if windows {
                for old in result.keys where old.caseInsensitiveCompare(name) == .orderedSame { result[old] = nil }
            }
            result[name] = value
        }
        return result
    }

    /// Where a program would be started from: Windows has no `/usr/bin/env`, so the CLI searches
    /// `PATH` itself, trying each extension in `PATHEXT` (`npm` is `npm.cmd`, `swift` is `swift.exe`).
    /// Elsewhere `nil`: `/usr/bin/env` does the search.
    static func findExecutable(_ name: String, environment: [String: String]) -> URL? {
        #if os(Windows)
        return findExecutable(name, environment: environment, windows: true) {
            FileManager.default.fileExists(atPath: $0)
        }
        #else
        return nil
        #endif
    }

    /// Search rules of Windows' command interpreter (testable everywhere): an explicit path is taken as
    /// is; otherwise each folder of `PATH` (`;`-separated, names compared case-insensitively) with the name
    /// itself if it has an extension from `PATHEXT`, else with each extension of `PATHEXT`.
    static func findExecutable(
        _ name: String, environment: [String: String], windows: Bool, exists: (String) -> Bool
    ) -> URL? {
        func variable(_ key: String) -> String? {
            environment.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
        }
        let extensions = (variable("PATHEXT") ?? ".COM;.EXE;.BAT;.CMD").split(separator: ";").map { $0.lowercased() }
        let hasExtension = extensions.contains { name.lowercased().hasSuffix($0) }
        let candidates = hasExtension ? [name] : extensions.map { name + $0 }
        if name.contains("/") || name.contains("\\") {
            return candidates.first(where: exists).map { URL(fileURLWithPath: $0) }
        }
        let separator: Character = windows ? ";" : ":"
        for folder in (variable("PATH") ?? "").split(separator: separator) where !folder.isEmpty {
            let base = folder.hasSuffix("\\") || folder.hasSuffix("/") ? String(folder) : folder + (windows ? "\\" : "/")
            if let match = candidates.map({ base + $0 }).first(where: exists) {
                return URL(fileURLWithPath: match)
            }
        }
        return nil
    }

    /// Text for a Swift string literal in a generated file (Windows paths contain backslashes).
    static func swiftStringLiteral(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    // MARK: Ctrl-C

    /// Runs `stop` and exits on Ctrl-C. The caller's loop blocks the main thread, so the handler runs
    /// elsewhere: a signal source on a background queue (POSIX), the console's handler thread (Windows).
    static func onInterrupt(_ stop: @escaping () -> Void) {
        #if os(Windows)
        interruptAction = stop
        SetConsoleCtrlHandler({ event in
            guard event == DWORD(CTRL_C_EVENT) || event == DWORD(CTRL_BREAK_EVENT) || event == DWORD(CTRL_CLOSE_EVENT) else {
                return false
            }
            interruptAction?()
            exit(0)
        }, true)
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

#if os(Windows)
nonisolated(unsafe) private var interruptAction: (() -> Void)?
#else
nonisolated(unsafe) private var interruptSource: DispatchSourceSignal?
#endif
