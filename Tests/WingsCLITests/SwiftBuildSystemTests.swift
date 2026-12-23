import Foundation
import Testing
@testable import WingsCLI

/// Detecting the machines hit by swiftlang/swift-build#2120 (#78).
@Suite("Swift build system on Windows")
struct SwiftBuildSystemTests {
    func isAffected(_ instances: [(path: String, version: String)], msvc: Set<String>) -> Bool {
        let objects = instances.map { ["installationPath": $0.path, "installationVersion": $0.version] }
        let json = try! JSONSerialization.data(withJSONObject: objects)
        return SwiftBuildSystem.isAffected(vswhere: json) { msvc.contains($0) }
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
        #expect(!SwiftBuildSystem.isAffected(vswhere: Data("not json".utf8)) { _ in true })
    }
}
