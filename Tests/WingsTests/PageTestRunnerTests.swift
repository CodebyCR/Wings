import Foundation
import Testing
@testable import Wings

/// The parts of the page test runner that need no window: finding specs, reading the child's
/// output, the report. The page side runs with `WINGS_SELFTEST=1 swift run WingsDemo`.
@Suite("Page test runner")
struct PageTestRunnerTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wings-specs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appending(path: "specs"), withIntermediateDirectories: true)
        for name in ["specs/b.js", "specs/a.js", "specs/notes.md", "single.js"] {
            try Data().write(to: folder.appending(path: name))
        }
    }

    @Test func findsSpecsInFoldersAndFiles() {
        let files = PageTestRunner.specFiles(from: "specs, single.js,missing.js", currentDirectory: folder)
        #expect(files.map(\.lastPathComponent) == ["a.js", "b.js", "single.js", "missing.js"])
        let absolute = PageTestRunner.specFiles(from: folder.appending(path: "specs").path, currentDirectory: URL(fileURLWithPath: "/"))
        #expect(absolute.map(\.lastPathComponent) == ["a.js", "b.js"])
        let sibling = PageTestRunner.specFiles(from: "../specs", currentDirectory: folder.appending(path: "specs"))
        #expect(sibling.map(\.lastPathComponent) == ["a.js", "b.js"])
    }

    @Test func startsOnlyWhenRequestedAndNeverInAChild() {
        #expect(PageTestRunner.requestedSpecs(environment: [:], currentDirectory: folder) == nil)
        #expect(PageTestRunner.requestedSpecs(environment: ["WINGS_SELFTEST": "0"], currentDirectory: folder) == nil)
        #expect(PageTestRunner.requestedSpecs(environment: ["WINGS_PAGE_TESTS": "specs"], currentDirectory: folder)?.count == 2)
        #expect(PageTestRunner.requestedSpecs(
            environment: ["WINGS_PAGE_TESTS": "specs", "WINGS_PAGE_SPEC": "specs/a.js"], currentDirectory: folder
        ) == nil)
        let selfTest = PageTestRunner.requestedSpecs(environment: ["WINGS_SELFTEST": "1"], currentDirectory: folder)
        #expect(selfTest == PageTestRunner.specFiles(from: "Tests/PageSpecs", currentDirectory: folder))
    }

    @Test func readsTheResultLineAmidOtherOutput() {
        let output = """
            some log line
            \(PageTestRunner.resultLine(json: #"[{"name":"a","ok":true,"ms":3},{"name":"b","ok":false,"error":"x"}]"#))
            """
        let result = PageTestRunner.result(file: "s.js", output: output, durationMs: 10)
        #expect(!result.ok)
        #expect(result.error == nil)
        #expect(result.tests == [
            .init(name: "a", ok: true, error: nil, ms: 3),
            .init(name: "b", ok: false, error: "x", ms: nil),
        ])
    }

    @Test func reportsSpecsThatProducedNoResults() {
        let error = PageTestRunner.result(file: "s.js", output: PageTestRunner.errorLine("SyntaxError: \"oops\""), durationMs: 1)
        #expect(error.error == #"SyntaxError: "oops""#)
        #expect(!error.ok)

        let crashed = PageTestRunner.result(file: "s.js", output: "Fatal error\n", durationMs: 1)
        #expect(crashed.error == "no result from the app; output: Fatal error")

        let empty = PageTestRunner.result(file: "s.js", output: PageTestRunner.resultLine(json: "[]"), durationMs: 1)
        #expect(empty.error == "the spec registered no tests")
        #expect(!empty.ok)
    }

    @Test func reportCountsTestsAndBrokenSpecs() {
        let passing = PageTestRunner.SpecResult(file: "a", ok: true, durationMs: 1, tests: [
            .init(name: "1", ok: true), .init(name: "2", ok: true),
        ])
        let failing = PageTestRunner.SpecResult(file: "b", ok: false, durationMs: 1, tests: [
            .init(name: "3", ok: false, error: "x"),
        ])
        let broken = PageTestRunner.SpecResult(file: "c", ok: false, durationMs: 1, tests: [], error: "timed out")

        #expect(PageTestRunner.Report(specs: [passing]).ok)
        let report = PageTestRunner.Report(specs: [passing, failing, broken])
        #expect(!report.ok)
        #expect(report.passed == 2)
        #expect(report.failed == 2)
        #expect(!PageTestRunner.Report(specs: []).ok) // no specs is a failure, not a pass

        let withSkip = PageTestRunner.Report(specs: [.init(file: "d", ok: true, durationMs: 1, tests: [
            .init(name: "4", ok: true), .init(name: "5", ok: true, skipped: "dev mode"),
        ])])
        #expect(withSkip.ok)
        #expect(withSkip.passed == 1)
        #expect(withSkip.skipped == 1)
        #expect(withSkip.failed == 0)
    }

    @Test func embedsTheSpecInTheHarness() {
        let script = PageTestRunner.pageScript(spec: #"test("x", () => {});"#)
        #expect(script.contains(#"test("x", () => {});"#))
        #expect(!script.contains("/*__WINGS_SPEC__*/"))
        #expect(script.contains("const eventually"))
        #expect(script.hasSuffix("return JSON.stringify(__wingsResults);\n"))
    }
}
