// wings – command line for Wings apps (#13).
//
//   wings new <Name> [--template js] [--wings-path <checkout>] [--in <folder>]
//   wings dev        run with live reload (in a project folder)
//   wings types      regenerate wings.d.ts from the shared module
//   wings build      release build
//   wings bundle     signed .app in dist/ (Windows: a folder)
//   wings update-key, wings release   signed updates (WingsUpdater)

import CWingsSupport
import Foundation
import WingsCLI

let usage = """
    usage: wings <command>

      new <Name> [--template js] [--wings-path <checkout>] [--in <folder>]
                    create a project (Wings from GitHub, or from a local checkout)
      dev           run the app with live reload (frontend: reload; Swift: rebuild + restart)
      types         regenerate wings.d.ts from the shared module
      build [--debug]
                    release build of the app (--debug: debug build, e.g. before `swift run`)
      bundle [--sign <identity>] [--output <folder>]
                    signed macOS app in dist/ (ad hoc unless an identity is given);
                    on Windows a folder dist/<Name>/ with the .exe, WebView2Loader.dll and resources
      update-key [--key <file>]
                    create the key that signs your updates (default: ~/.config/wings/update-key)
      release [--sign <identity>] [--notes <file>] [--key <file>]
                    bundle, zip and signed update.json in dist/release/, for WingsUpdater (macOS)
      version       print the version

    """

func option(_ name: String, in arguments: inout [String]) -> String? {
    guard let index = arguments.firstIndex(of: name), index + 1 < arguments.count else { return nil }
    let value = arguments[index + 1]
    arguments.removeSubrange(index...index + 1)
    return value
}

wings_stdout_line_buffered() // keep our lines in order with the app's output (wings dev)

var arguments = Array(CommandLine.arguments.dropFirst())
let command = arguments.isEmpty ? "help" : arguments.removeFirst()
let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

do {
    switch command {
    case "new":
        let template = option("--template", in: &arguments) ?? "js"
        let wingsPath = option("--wings-path", in: &arguments)
        let parent = option("--in", in: &arguments).map { URL(fileURLWithPath: $0, relativeTo: here) } ?? here
        guard let name = arguments.first else { throw CLIError("wings new needs a project name.\n\n\(usage)") }
        let wings: WingsDependency = wingsPath.map {
            .local(URL(fileURLWithPath: $0, relativeTo: here).standardizedFileURL)
        } ?? .github
        let root = try NewProject.create(name: name, template: template, wings: wings, in: parent.standardizedFileURL)
        print("""
            created \(root.path)

              cd \(root.lastPathComponent)
              wings dev

            """)
    case "dev":
        try Commands.dev(root: here, config: try ProjectConfig.load(from: here))
    case "types":
        try Commands.types(root: here, config: try ProjectConfig.load(from: here))
    case "build":
        let debug = arguments.contains("--debug")
        try Commands.build(root: here, config: try ProjectConfig.load(from: here), release: !debug)
    case "bundle":
        let identity = option("--sign", in: &arguments)
        let output = option("--output", in: &arguments).map { URL(fileURLWithPath: $0, relativeTo: here).standardizedFileURL }
        try AppBundler.bundle(root: here, config: try ProjectConfig.load(from: here), signIdentity: identity, output: output)
    case "update-key":
        let file = option("--key", in: &arguments).map { URL(fileURLWithPath: $0, relativeTo: here).standardizedFileURL } ?? Release.defaultKeyFile
        let publicKey = try Release.makeKey(at: file)
        print("""
            private key: \(file.path)
              Keep it secret and back it up: without it you can't update the apps you shipped.
            public key, for your app:
              Updater(feed: …, publicKey: "\(publicKey)")
            """)
    case "release":
        let identity = option("--sign", in: &arguments)
        let notes = try option("--notes", in: &arguments).map { try String(contentsOf: URL(fileURLWithPath: $0, relativeTo: here), encoding: .utf8) }
        let key = option("--key", in: &arguments).map { URL(fileURLWithPath: $0, relativeTo: here).standardizedFileURL }
        try Release.release(root: here, config: try ProjectConfig.load(from: here), signIdentity: identity, notes: notes, keyFile: key)
    case "version", "--version":
        print("wings \(WingsVersion.current)")
    case "help", "--help", "-h":
        print(usage)
    default:
        throw CLIError("Unknown command '\(command)'.\n\n\(usage)")
    }
} catch {
    FileHandle.standardError.write(Data("wings: \(error)\n".utf8))
    exit(1)
}
