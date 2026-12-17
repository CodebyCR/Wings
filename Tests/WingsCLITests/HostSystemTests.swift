import Foundation
import Testing
@testable import WingsCLI

/// The Windows rules of the CLI, checked on every system (#58).
@Suite("CLI on Windows")
struct HostSystemTests {
    let files: Set<String> = [
        "C:\\Program Files\\nodejs\\npm.cmd",
        "C:\\Program Files\\nodejs\\node.exe",
        "C:\\Swift\\bin\\swift.exe",
        "C:\\Tools\\swift.cmd", // later in PATH: must not win
        "D:\\project\\tool.exe",
    ]
    let environment = [
        "Path": "C:\\Swift\\bin;C:\\Program Files\\nodejs\\;;C:\\Tools", // Windows spells it "Path"
        "PATHEXT": ".COM;.EXE;.BAT;.CMD",
    ]

    func find(_ name: String, _ environment: [String: String]? = nil) -> String? {
        HostSystem.findExecutable(name, environment: environment ?? self.environment, windows: true) { files.contains($0) }?
            .withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } }
    }

    @Test func findsProgramsLikeTheCommandInterpreter() {
        #expect(find("swift")?.hasSuffix("swift.exe") == true)
        #expect(find("npm")?.hasSuffix("npm.cmd") == true) // npm is a batch file
        #expect(find("node.exe")?.hasSuffix("node.exe") == true)
        #expect(find("NPM.CMD") == nil) // extensions as given; the file system decides about case
        #expect(find("missing") == nil)
    }

    @Test func takesExplicitPathsAsTheyAre() {
        #expect(find("D:\\project\\tool")?.hasSuffix("tool.exe") == true)
        #expect(find("D:\\project\\tool.exe")?.hasSuffix("tool.exe") == true)
        #expect(find("D:\\project\\other") == nil)
    }

    @Test func defaultsPathextWhenUnset() {
        #expect(find("npm", ["PATH": "C:\\Program Files\\nodejs"])?.hasSuffix("npm.cmd") == true)
    }

    @Test func executableNames() {
        #expect(HostSystem.executableName("Notes", windows: true) == "Notes.exe")
        #expect(HostSystem.executableName("Notes", windows: false) == "Notes")
    }

    @Test func windowsCheckoutPathsStayValidSwift() throws {
        let line = WingsDependency.path("C:\\Users\\Chris\\Wings").packageLine
        #expect(line == #".package(path: "C:\\Users\\Chris\\Wings")"#)
        let package = try NewProject.files(name: "Notes", template: "js", wings: .path("C:\\Users\\x\\Wings"))["Package.swift"]!
        #expect(package.contains(#"path: "C:\\Users\\x\\Wings""#))
    }

    @Test func loaderArchitecture() {
        #expect(WebView2Loader.architecture(["PROCESSOR_ARCHITECTURE": "AMD64"]) == "x64")
        #expect(WebView2Loader.architecture(["Processor_Architecture": "ARM64"]) == "arm64")
        #expect(WebView2Loader.architecture([:]) == "x64")
    }

    @Test func sha256MatchesTheStandardVectors() {
        #expect(SHA256.hex(of: Data()) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(SHA256.hex(of: Data("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(SHA256.hex(of: Data("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8))
            == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
        #expect(SHA256.hex(of: Data(repeating: 0x61, count: 1_000_000))
            == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
    }

    @Test func checkedInHeadersMatchTheLoaderVersion() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let readme = try String(contentsOf: root.appending(path: "Sources/CWingsWebView2/vendor/README.md"), encoding: .utf8)
        #expect(readme.contains("**\(WebView2Loader.version)**"))
        let script = try String(contentsOf: root.appending(path: "Scripts/windows/fetch-webview2.ps1"), encoding: .utf8)
        #expect(script.contains("$Version = '\(WebView2Loader.version)'"))
        #expect(script.contains("$Sha256 = '\(WebView2Loader.packageSHA256)'"))
    }
}
