import FractalCore
import JavaScriptKit
import WingsClient

/// Who computes the picture. All three run FractalCore.
enum Engine: String, CaseIterable {
    case webAssembly = "WebAssembly"
    case nativeOneCore = "Native, 1 core"
    case nativeAllCores = "Native, all cores"
}

/// Puts pictures onto the page's canvas. Cancelling the task stops the work.
struct Painter {
    let canvas: JSObject
    let context: JSObject

    init() {
        canvas = JSObject.global.document.getElementById("picture").object!
        context = canvas.getContext!("2d").object!
    }

    /// Computes and shows the picture; returns the milliseconds until all of it was there.
    func paint(_ request: FractalRequest, with engine: Engine) async throws -> Double {
        if canvas.width.number != Double(request.width) || canvas.height.number != Double(request.height) {
            canvas.width = .number(Double(request.width))
            canvas.height = .number(Double(request.height))
        }
        switch engine {
        case .webAssembly: return try await paintHere(request)
        case .nativeOneCore: return try await paintInHost(request, allCores: false)
        case .nativeAllCores: return try await paintInHost(request, allCores: true)
        }
    }

    // MARK: In the page

    /// WebAssembly shares the page's only thread, so this shows a rough picture first and then lets the page
    /// breathe between bands of rows. Only the time spent computing and drawing counts.
    private func paintHere(_ request: FractalRequest) async throws -> Double {
        try await nextTurn() // a newer request may already be waiting
        drawPreview(request.reduced(by: 4), over: request)
        try await nextTurn()

        let renderer = FractalRenderer(request)
        var band = [UInt32](repeating: 0, count: request.width * request.height)
        var total = 0.0
        var row = 0
        while row < request.height {
            let start = now()
            let firstRow = row
            var count = 0
            repeat {
                let rows = row..<min(row + 4, request.height)
                band.withUnsafeMutableBufferPointer { band in
                    renderer.render(rows: rows, into: UnsafeMutableBufferPointer(rebasing: band[(count * request.width)...]))
                }
                count += rows.count
                row = rows.upperBound
            } while row < request.height && now() - start < 12
            draw(band[..<(count * request.width)], width: request.width, height: count, at: firstRow, on: context)
            total += now() - start
            try await nextTurn()
        }
        return total
    }

    private func drawPreview(_ small: FractalRequest, over request: FractalRequest) {
        var pixels = [UInt32](repeating: 0, count: small.width * small.height)
        pixels.withUnsafeMutableBufferPointer { FractalRenderer(small).render(rows: 0..<small.height, into: $0) }
        let preview = JSObject.global.document.createElement("canvas").object!
        preview.width = .number(Double(small.width))
        preview.height = .number(Double(small.height))
        draw(pixels[...], width: small.width, height: small.height, at: 0, on: preview.getContext!("2d").object!)
        _ = context.drawImage!(preview, 0, 0, request.width, request.height)
    }

    private func draw(_ pixels: ArraySlice<UInt32>, width: Int, height: Int, at row: Int, on context: JSObject) {
        let bytes = pixels.withUnsafeBytes { JSUInt8ClampedArray(buffer: $0.bindMemory(to: UInt8.self)) }
        let image = JSObject.global.ImageData.object!.new(bytes.jsObject, width, height)
        _ = context.putImageData!(image, 0, row)
    }

    /// Lets the page handle input and show what was drawn. Throws if the task was cancelled meanwhile.
    private func nextTurn() async throws {
        try await Task.sleep(nanoseconds: 1)
        try Task.checkCancellation()
    }

    private func now() -> Double { JSObject.global.performance.now().number ?? 0 }

    // MARK: In the host

    /// The time includes the way to the host and back. The pixels go from the answer straight to the canvas.
    private func paintInHost(_ request: FractalRequest, allCores: Bool) async throws -> Double {
        let start = now()
        let arguments = try JSValueEncoder().encode(NativeRequest(picture: request, allCores: allCores))
        let wings = JSObject.global.wings.object!
        let blob = try await JSPromise(wings.invokeBinary!(NativeRequest.command, JSValue.undefined, arguments).object!)!.value
        let buffer = try await JSPromise(blob.arrayBuffer().object!)!.value
        try Task.checkCancellation()
        let bytes = JSObject.global.Uint8ClampedArray.object!.new(buffer)
        _ = context.putImageData!(JSObject.global.ImageData.object!.new(bytes, request.width, request.height), 0, 0)
        return now() - start
    }
}
