//
//  Fractals
//
//  The page computes the picture itself (WebAssembly) or asks the host for it (native code). Both run FractalCore.
//      Scripts/build-wasm-frontend.sh fractals && cd Examples/Fractals && swift run -c release
//

import FractalCore
import Foundation
import Wings

/// Renders in bands; whichever core is free takes the next one.
func renderNatively(_ request: NativeRequest) async throws -> BinaryPayload {
    let picture = request.picture
    guard picture.isValid else {
        throw CommandError(code: "invalid_picture", message: "The picture is too large or has no size.")
    }
    let renderer = FractalRenderer(picture)
    let cores = request.allCores ? ProcessInfo.processInfo.activeProcessorCount : 1
    let bandHeight = cores == 1 ? picture.height : max(1, picture.height / (cores * 8))

    let bands = await withTaskGroup(of: (Int, Data).self) { group in
        for start in stride(from: 0, to: picture.height, by: bandHeight) {
            group.addTask {
                let rows = start..<min(start + bandHeight, picture.height)
                var data = Data(count: rows.count * picture.width * 4)
                data.withUnsafeMutableBytes { renderer.render(rows: rows, into: $0.bindMemory(to: UInt32.self)) }
                return (start, data)
            }
        }
        return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
    }
    var pixels = Data(capacity: picture.width * picture.height * 4)
    for start in bands.keys.sorted() { pixels.append(bands[start]!) }
    return BinaryPayload(pixels)
}

let web = Bundle.module.url(forResource: "Web", withExtension: nil)!
guard FileManager.default.fileExists(atPath: web.appending(path: "app/index.js").path)
    || ProcessInfo.processInfo.environment["WINGS_DEV_FRONTEND"] != nil else {
    print("The page isn't built yet. Run Scripts/build-wasm-frontend.sh fractals in the Wings repository, or `wings dev` here.")
    exit(1)
}

MainActor.assumeIsolated {
    let app = WingsApp(frontend: web, options: WindowOptions(
        title: "Fractals", width: 960, height: 680, minWidth: 480, minHeight: 320,
        capabilities: Capabilities(commands: [NativeRequest.command], events: [])
    ))
    app.commands.registerBinary(NativeRequest.command) { (request: NativeRequest, _: BinaryPayload) in
        try await renderNatively(request)
    }
    app.run()
}
