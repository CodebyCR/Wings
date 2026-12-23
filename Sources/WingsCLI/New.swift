//
//  New.swift
//  WingsCLI
//

import Foundation

public enum NewProject {
    /// A project name must be a Swift type name (it names the app, the shared module and the API).
    public static func validate(_ name: String) throws {
        guard let first = name.first, first.isLetter, first.isUppercase,
              name.allSatisfy({ $0.isLetter || $0.isNumber }), name.unicodeScalars.allSatisfy(\.isASCII) else {
            throw CLIError("'\(name)' isn't a valid project name: use letters and digits, starting with a capital letter (e.g. NoteTaker).")
        }
    }

    /// Files of a new project, path → contents, placeholders filled in.
    public static let templates = ["js", "swift"]

    public static func files(name: String, template: String, wings: WingsDependency) throws -> [String: String] {
        try validate(name)
        let chosen: [String: String]
        switch template {
        case "js": chosen = Templates.javaScript
        case "swift": chosen = Templates.swift
        default: throw CLIError("Unknown template '\(template)'. Available: \(templates.joined(separator: ", ")).")
        }
        let replacements = [
            "{{Name}}": name,
            "{{WingsPackage}}": wings.packageLine,
            "{{WingsPackageName}}": wings.packageName,
            "{{SwiftVersion}}": WasmFrontend.swiftVersion,
        ]
        func fill(_ text: String) -> String {
            replacements.reduce(text) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
        }
        var files: [String: String] = [:]
        for (path, contents) in Templates.common.merging(chosen, uniquingKeysWith: { _, specific in specific }) {
            files[fill(path)] = fill(contents)
        }
        guard template == "js" else { return files }
        // The mocks for frontend tests, as shipped with this CLI.
        for resource in ["wings-mocks.js", "wings-mocks.d.ts"] {
            guard let url = Bundle.module.url(forResource: resource, withExtension: nil) else {
                throw CLIError("\(resource) is missing from the CLI bundle.")
            }
            files["Tests/Frontend/\(resource)"] = try String(contentsOf: url, encoding: .utf8)
        }
        return files
    }

    public static func config(name: String, template: String = "js") -> ProjectConfig {
        if template == "swift" {
            return ProjectConfig(
                app: name,
                shared: "Sources/\(name)Shared",
                frontend: .init(kind: "swift", path: "Sources/\(name)/Web", package: "Frontend", product: "\(name)Frontend"),
                types: nil,
                bundle: defaultBundle(name)
            )
        }
        return ProjectConfig(
            app: name,
            shared: "Sources/\(name)Shared",
            frontend: .init(kind: "js", path: "Sources/\(name)/Frontend"),
            types: "Sources/\(name)/Frontend/wings.d.ts",
            bundle: defaultBundle(name)
        )
    }

    /// Visible in wings.json so the identifier gets changed before shipping.
    static func defaultBundle(_ name: String) -> ProjectConfig.BundleSettings {
        .init(identifier: "com.example.\(name.lowercased())", version: "0.1.0")
    }

    /// Creates the project folder `parent/name` and returns it.
    @discardableResult
    public static func create(name: String, template: String, wings: WingsDependency, in parent: URL) throws -> URL {
        let root = parent.appending(path: name)
        guard !FileManager.default.fileExists(atPath: root.path) else {
            throw CLIError("\(root.path) already exists.")
        }
        let files = try files(name: name, template: template, wings: wings)
        for (path, contents) in files.sorted(by: { $0.key < $1.key }) {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // The folder is new, so nothing to replace atomically. On Windows the rename that needs can fail
            // while another program (a virus scanner) looks at the file.
            try contents.write(to: url, atomically: false, encoding: .utf8)
        }
        let config = config(name: name, template: template)
        try config.write(to: root)
        try Commands.types(root: root, config: config, quiet: true)
        return root
    }
}
