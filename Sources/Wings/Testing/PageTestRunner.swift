//
//  PageTestRunner.swift
//  Wings
//
//  Page tests: JavaScript specs that run in the app's real webview (macOS has no WebDriver for
//  WKWebView). Every Wings app has the runner built in, through `WingsApp.run()`:
//
//    WINGS_PAGE_TESTS=Tests/PageSpecs swift run MyApp     # all specs in a folder (or files, comma separated)
//    WINGS_PAGE_REPORT=report.json                        # optional: write the JSON report there
//    WINGS_PAGE_TIMEOUT=30                                # optional: seconds per spec (default 30)
//
//  The runner starts the app once per spec as a child process (`WINGS_PAGE_SPEC=<file>`), so each
//  spec gets a fresh app. Host independent: only Foundation; the host runs the spec in its webview.
//

import Foundation

public enum PageTestRunner {
    public static let testsVariable = "WINGS_PAGE_TESTS"
    public static let specVariable = "WINGS_PAGE_SPEC"
    public static let reportVariable = "WINGS_PAGE_REPORT"
    public static let timeoutVariable = "WINGS_PAGE_TIMEOUT"
    /// Short form for the default folder: `WINGS_SELFTEST=1` runs `Tests/PageSpecs`.
    public static let selfTestVariable = "WINGS_SELFTEST"
    public static let defaultFolder = "Tests/PageSpecs"
    /// The child prints its result on one line starting with this marker.
    public static let resultMarker = "WINGS_PAGE_RESULT "
    /// Command the host registers in a spec process for `host.openedExternally()`.
    public static let openedExternallyCommand = "__wings_test_openedExternally"
    /// Command the host registers in a spec process for `host.openStreams()`.
    public static let openStreamsCommand = "__wings_test_openStreams"
    /// Commands behind `host.windows()`, `host.evaluateIn()`, `host.focus()`, `host.menus()`, `host.performMenu()`.
    public static let windowsCommand = "__wings_test_windows"
    public static let evaluateInWindowCommand = "__wings_test_evaluateIn"
    public static let focusWindowCommand = "__wings_test_focus"
    public static let menusCommand = "__wings_test_menus"
    public static let performMenuCommand = "__wings_test_performMenu"
    /// Command behind `host.answerDialogs()`.
    public static let answerDialogsCommand = "__wings_test_answerDialogs"
    /// Command behind `host.closeDialog()`.
    public static let closeDialogCommand = "__wings_test_closeDialog"
    /// All of them; a spec may call them from windows with limited `Capabilities` too.
    static let hostCommands: Set<String> = [
        openedExternallyCommand, openStreamsCommand, windowsCommand, evaluateInWindowCommand,
        focusWindowCommand, menusCommand, performMenuCommand, answerDialogsCommand,
        closeDialogCommand,
    ]

    public struct WindowInfo: Codable, Sendable, Equatable {
        public var label: String
        public var title: String
        public var url: String
        public var width: Double
        public var height: Double
        public var minWidth: Double
        public var minHeight: Double
        public var titlebarTransparent: Bool
        public var titleVisible: Bool
        public var fullSizeContent: Bool
        public var opaque: Bool
        public var isKey: Bool
        /// Front-most of the app's windows (key windows need an active app, which a test process isn't).
        public var isFront: Bool
    }

    public struct MenuInfo: Codable, Sendable, Equatable {
        public struct Item: Codable, Sendable, Equatable {
            public var title: String
            public var key: String
            public var modifiers: String
        }
        public var title: String
        public var items: [Item]
    }

    public struct EvaluateInWindow: Codable, Sendable {
        public var label: String
        /// Body of an async function; return a string (e.g. JSON.stringify(…)).
        public var script: String
    }

    /// What a dialog answers in a spec process; nothing set means cancelled.
    public struct DialogAnswer: Codable, Sendable {
        /// Paths as pages write them (`$name/…` or absolute).
        public var paths: [String]?
        public var ok: Bool?
        /// Show the real dialog instead; the spec closes it with `host.closeDialog()` (Windows only).
        public var native: Bool?
    }

    public struct CloseDialog: Codable, Sendable {
        /// Press OK instead of Cancel.
        public var ok: Bool
    }

    public struct DialogAnswers: Codable, Sendable {
        public var answers: [DialogAnswer]
    }

    public struct WindowLabel: Codable, Sendable {
        public var label: String
    }

    public struct MenuPath: Codable, Sendable {
        /// "Menu/Item", e.g. "Edit/Copy".
        public var path: String
    }

    // MARK: Model

    public struct TestResult: Codable, Sendable, Equatable {
        public var name: String
        public var ok: Bool
        public var error: String?
        public var ms: Int?
        /// Why the test didn't run (`test(name, fn, { skip: "reason" })`); counts as neither passed nor failed.
        public var skipped: String?
        /// What the test function returned, as JSON (e.g. measurements).
        public var result: String?

        public init(
            name: String, ok: Bool, error: String? = nil, ms: Int? = nil, skipped: String? = nil, result: String? = nil
        ) {
            self.name = name
            self.ok = ok
            self.error = error
            self.ms = ms
            self.skipped = skipped
            self.result = result
        }
    }

    public struct SpecResult: Codable, Sendable, Equatable {
        public var file: String
        public var ok: Bool
        public var durationMs: Int
        public var tests: [TestResult]
        /// Set when the spec didn't produce results (syntax error, crash, timeout, no tests).
        public var error: String?
    }

    public struct Report: Codable, Sendable, Equatable {
        public var ok: Bool
        public var passed: Int
        public var failed: Int
        public var skipped: Int
        public var specs: [SpecResult]

        public init(specs: [SpecResult]) {
            self.specs = specs
            let tests = specs.flatMap(\.tests)
            skipped = tests.filter { $0.skipped != nil }.count
            passed = tests.filter { $0.ok && $0.skipped == nil }.count
            failed = tests.filter { !$0.ok }.count + specs.filter { $0.error != nil }.count
            ok = !specs.isEmpty && specs.allSatisfy(\.ok)
        }
    }

    // MARK: Parent

    /// The specs to run if this process was started as a runner, else nil.
    public static func requestedSpecs(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        currentDirectory: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    ) -> [URL]? {
        guard environment[specVariable] == nil else { return nil } // we are a child
        let request = environment[testsVariable] ?? (environment[selfTestVariable] == "1" ? defaultFolder : nil)
        guard let request else { return nil }
        return specFiles(from: request, currentDirectory: currentDirectory)
    }

    /// `.js` files named by `request` (comma separated files or folders), folders sorted by name.
    public static func specFiles(from request: String, currentDirectory: URL) -> [URL] {
        request.split(separator: ",").flatMap { part -> [URL] in
            let path = part.trimmingCharacters(in: .whitespaces)
            // Without "..": Windows can't list a folder whose path contains it.
            let url = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : currentDirectory.appending(path: path)).standardizedFileURL
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return [url] }
            guard isDirectory.boolValue else { return [url] }
            let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
            return files.filter { $0.pathExtension == "js" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
    }

    /// Runs every spec in its own child process, prints a summary, writes the report and exits
    /// with 0 if all passed.
    public static func runAndExit(specs: [URL]) -> Never {
        let environment = ProcessInfo.processInfo.environment
        let timeout = environment[timeoutVariable].flatMap(Double.init) ?? 30
        guard let executable = Bundle.main.executableURL else {
            print("Page tests: can't find the app's executable.")
            exit(1)
        }
        if specs.isEmpty { print("Page tests: no specs found.") }

        var results: [SpecResult] = []
        for spec in specs {
            let result = runChild(executable: executable, spec: spec, timeout: timeout, environment: environment)
            results.append(result)
            print(summary(of: result))
        }
        let report = Report(specs: results)
        print("Page tests: \(report.passed) passed, \(report.failed) failed, \(report.skipped) skipped, \(results.count) specs.")

        if let path = environment[reportVariable] {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            do {
                try encoder.encode(report).write(to: URL(fileURLWithPath: path))
            } catch {
                print("Page tests: couldn't write the report to \(path): \(error)")
                exit(1)
            }
        }
        exit(report.ok ? 0 : 1)
    }

    static func runChild(executable: URL, spec: URL, timeout: Double, environment: [String: String]) -> SpecResult {
        let start = Date()
        func elapsed() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
        let file = spec.path

        guard FileManager.default.isReadableFile(atPath: file) else {
            return SpecResult(file: file, ok: false, durationMs: 0, tests: [], error: "spec file not found")
        }

        var childEnvironment = environment
        childEnvironment[testsVariable] = nil
        childEnvironment[selfTestVariable] = nil
        childEnvironment[reportVariable] = nil
        childEnvironment[specVariable] = file

        let process = Process()
        process.executableURL = executable
        process.environment = childEnvironment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output

        let collected = OutputBuffer()
        output.fileHandleForReading.readabilityHandler = { handle in collected.append(handle.availableData) }
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }

        do {
            try process.run()
        } catch {
            return SpecResult(file: file, ok: false, durationMs: elapsed(), tests: [], error: "couldn't start: \(error)")
        }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = finished.wait(timeout: .now() + 2)
            #if !os(Windows) // terminate() already is TerminateProcess there
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            #endif
            output.fileHandleForReading.readabilityHandler = nil
            return SpecResult(
                file: file, ok: false, durationMs: elapsed(), tests: [],
                error: "timed out after \(Int(timeout)) s" + tail(of: collected.text)
            )
        }
        // Don't read to the end of the pipe: the webview's helper processes (WebKitGTK) inherit it and
        // may hold it open after the app exited. The result line is all we need; give it a moment.
        let deadline = Date().addingTimeInterval(2)
        while !hasResultLine(collected.text), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        output.fileHandleForReading.readabilityHandler = nil
        return result(file: file, output: collected.text, durationMs: elapsed())
    }

    /// The marker line has arrived completely (it ends with a newline).
    static func hasResultLine(_ output: String) -> Bool {
        guard let marker = output.range(of: resultMarker, options: .backwards) else { return false }
        return output[marker.upperBound...].contains(where: \.isNewline)
    }

    /// Turns the child's output into a result: the marker line carries the JSON list of tests.
    static func result(file: String, output: String, durationMs: Int) -> SpecResult {
        guard let line = output.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix(resultMarker) }) else {
            return SpecResult(file: file, ok: false, durationMs: durationMs, tests: [],
                              error: "no result from the app" + tail(of: output))
        }
        let json = line.dropFirst(resultMarker.count)
        if let tests = try? JSONDecoder().decode([TestResult].self, from: Data(json.utf8)) {
            let error = tests.isEmpty ? "the spec registered no tests" : nil
            return SpecResult(file: file, ok: error == nil && tests.allSatisfy(\.ok), durationMs: durationMs,
                              tests: tests, error: error)
        }
        // Not a list: the child reports an error string (`{"error": …}`).
        let error = (try? JSONDecoder().decode([String: String].self, from: Data(json.utf8)))?["error"]
        return SpecResult(file: file, ok: false, durationMs: durationMs, tests: [], error: error ?? String(json))
    }

    static func summary(of spec: SpecResult) -> String {
        var lines = ["\(spec.ok ? "✔" : "✘") \(URL(fileURLWithPath: spec.file).lastPathComponent) (\(spec.durationMs) ms)"]
        for test in spec.tests {
            if let reason = test.skipped {
                lines.append("    ↷ \(test.name) – skipped: \(reason)")
            } else {
                lines.append("    \(test.ok ? "✔" : "✘") \(test.name)" + (test.error.map { " – \($0)" } ?? ""))
                if let result = test.result { lines.append("        → \(result)") }
            }
        }
        if let error = spec.error { lines.append("    ✘ \(error)") }
        return lines.joined(separator: "\n")
    }

    private static func tail(of output: String) -> String {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "" : "; output: " + String(trimmed.suffix(500))
    }

    // MARK: Child

    /// The page script for a spec: helpers, the spec, then the loop that runs its tests.
    public static func pageScript(spec source: String) -> String {
        harness.replacingOccurrences(of: "/*__WINGS_SPEC__*/", with: source)
    }

    /// The line the child prints before it exits.
    public static func resultLine(json: String) -> String {
        resultMarker + json
    }

    /// Result line for a spec that couldn't run (e.g. a syntax error in it).
    public static func errorLine(_ message: String) -> String {
        let json = (try? JSONEncoder().encode(["error": message])).map { String(decoding: $0, as: UTF8.self) }
        return resultMarker + (json ?? #"{"error":"unknown"}"#)
    }

    static var harness: String {
        guard let url = Bundle.module.url(forResource: "page-test-harness", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8)
        else { preconditionFailure("page-test-harness.js missing from the Wings bundle") }
        return source
    }
}

/// Collects child output from the pipe's background handler.
private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.withLock { data.append(chunk) }
    }

    var text: String {
        lock.withLock { String(decoding: data, as: UTF8.self) }
    }
}
