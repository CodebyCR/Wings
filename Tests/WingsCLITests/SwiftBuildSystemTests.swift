import Foundation
import Testing
@testable import WingsCLI

/// Detecting the machines hit by swiftlang/swift-build#2120 (#78).
@Suite("Swift build system on Windows")
struct SwiftBuildSystemTests {
    func isAffected(_ instances: [(path: String, version: String)], msvc: Set<String>) -> Bool {
        let objects = instances.map { ["installationPath": $0.path, "installationVersion": $0.version] }
        let json = try! JSONSerialization.data(withJSONObject: objects)
        return SwiftBuildSystem.fallbackInstallation(vswhere: json) { msvc.contains($0) } != nil
    }

    @Test func fallsBackToTheNewestInstanceWithCppTools() throws {
        let objects = [("2019", "16.11"), ("SSMS", "22.13"), ("2022", "17.14")]
            .map { ["installationPath": $0.0, "installationVersion": $0.1] }
        let json = try JSONSerialization.data(withJSONObject: objects)
        #expect(SwiftBuildSystem.fallbackInstallation(vswhere: json) { $0 != "SSMS" } == "2022")
    }

    @Test func onlyChangedVariablesOfTheVisualStudioEnvironment() {
        let output = "INCLUDE=C:\\inc\r\nPath=C:\\vc;C:\\old\r\nHOME=C:\\me\r\nFLAGS=a=b\r\nnoise\r\n=C:=C:\\x\r\n"
        let changed = SwiftBuildSystem.changedVariables(setOutput: output, current: ["PATH": "C:\\old", "Home": "C:\\me"])
        #expect(changed == ["INCLUDE": "C:\\inc", "Path": "C:\\vc;C:\\old", "FLAGS": "a=b"])
    }

    @Test func swiftFrontendsAreRejectedOnWindowsOnly() {
        #expect(WasmFrontend.unsupportedHost(windows: true)?.contains("JavaScript frontend") == true)
        #expect(WasmFrontend.unsupportedHost(windows: false) == nil)
    }

    @Test func variableNamesOfWindowsIgnoreCase() {
        #expect(HostSystem.merge(["Path": "a"], with: ["PATH": "b"], windows: true) == ["PATH": "b"])
        #expect(HostSystem.merge(["Path": "a"], with: ["PATH": "b"], windows: false) == ["Path": "a", "PATH": "b"])
    }

    @Test func newestInstanceWithoutCppTools() {
        #expect(isAffected([("VS", "17.14.38010.16"), ("SSMS", "22.13.12514.329")], msvc: ["VS"]))
    }

    @Test func newestInstanceWithCppTools() {
        #expect(!isAffected([("VS", "17.14.38010.16")], msvc: ["VS"]))
        #expect(!isAffected([("VS", "18.0.1"), ("SSMS", "17.14")], msvc: ["VS"]))
    }

    @Test func versionsAreComparedAsNumbers() {
        #expect(isAffected([("VS", "17.9.0"), ("SSMS", "17.14.0")], msvc: ["VS"]))
    }

    @Test func nothingToFallBackTo() {
        #expect(!isAffected([("SSMS", "22.13")], msvc: []))
        #expect(!isAffected([], msvc: []))
        #expect(SwiftBuildSystem.fallbackInstallation(vswhere: Data("not json".utf8)) { _ in true } == nil)
    }
}
