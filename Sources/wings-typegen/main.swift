// wings-typegen: writes wings.d.ts for a shared module (see WingsTypeGen).
//
//   swift run wings-typegen <source files or folders …> --output <file.d.ts> [--module <name>]
//
// Warnings go to stderr; the exit code is 0 unless arguments or files are wrong.

import Foundation
import WingsTypeGen

var paths: [String] = []
var output: String?
var module: String?
var arguments = CommandLine.arguments.dropFirst()
while let argument = arguments.popFirst() {
    switch argument {
    case "--output", "-o": output = arguments.popFirst()
    case "--module": module = arguments.popFirst()
    case "--help", "-h":
        print("usage: wings-typegen <swift files or folders …> --output <wings.d.ts> [--module <name>]")
        exit(0)
    default: paths.append(argument)
    }
}
guard !paths.isEmpty, let output else {
    FileHandle.standardError.write(Data("usage: wings-typegen <swift files or folders …> --output <wings.d.ts> [--module <name>]\n".utf8))
    exit(2)
}

var sources: [(name: String, text: String)] = []
for path in paths {
    let url = URL(fileURLWithPath: path)
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
        FileHandle.standardError.write(Data("wings-typegen: \(path) not found\n".utf8))
        exit(1)
    }
    let files = isDirectory.boolValue
        ? (FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? [])
            .filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
        : [url]
    for file in files {
        sources.append((name: file.lastPathComponent, text: try String(contentsOf: file, encoding: .utf8)))
    }
}

let name = module ?? URL(fileURLWithPath: paths[0]).lastPathComponent
let result = TypeScriptGenerator().generate(sources: sources, moduleName: name)
for warning in result.warnings {
    FileHandle.standardError.write(Data("wings-typegen: warning: \(warning)\n".utf8))
}
try result.typeScript.write(toFile: output, atomically: true, encoding: .utf8)
print("wrote \(output) (\(sources.count) Swift files, \(result.warnings.count) warnings)")
