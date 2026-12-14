//
//  ImageCommands.swift
//  WingsDemo
//
//  Binary commands on raw bytes: SHA-256 (portable Swift) and a grayscale thumbnail with the platform's
//  image library (ImageIO on macOS, GdkPixbuf on Linux). Platform-specific code in an app looks like this.
//

import Foundation
import Wings

#if canImport(ImageIO)
import ImageIO
import UniformTypeIdentifiers
#elseif os(Linux)
import CWebKitGTK
#endif

@MainActor
func registerImageCommands(on app: WingsApp) {
    app.commands.registerBinary("sha256") { (body: BinaryPayload) in
        BinaryPayload(SHA256.hash(body.data), contentType: "application/octet-stream")
    }
    app.commands.registerBinary("grayscale") { (arguments: ImageArguments, body: BinaryPayload) in
        try grayscalePNG(body.data, maxSize: arguments.maxSize ?? 512)
    }
}

#if canImport(ImageIO)
/// Decodes any image ImageIO knows, scales it down and returns a grayscale PNG.
func grayscalePNG(_ data: Data, maxSize: Int) throws -> BinaryPayload {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceThumbnailMaxPixelSize: maxSize,
          ] as CFDictionary),
          let context = CGContext(
              data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
          )
    else { throw CommandError(code: "not_an_image", message: "The bytes are not an image ImageIO can read.") }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let output = NSMutableData()
    guard let gray = context.makeImage(),
          let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
    else { throw CommandError(code: "encoding_failed", message: "Couldn't encode the PNG.") }
    CGImageDestinationAddImage(destination, gray, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw CommandError(code: "encoding_failed", message: "Couldn't encode the PNG.")
    }
    return BinaryPayload(output as Data, contentType: "image/png")
}
#elseif os(Linux)
/// Decodes any image GdkPixbuf knows, scales it down and returns a grayscale PNG.
func grayscalePNG(_ data: Data, maxSize: Int) throws -> BinaryPayload {
    let loader = gdk_pixbuf_loader_new()
    defer { g_object_unref(UnsafeMutableRawPointer(loader)) }
    let loaded = data.withUnsafeBytes { gdk_pixbuf_loader_write(loader, $0.baseAddress, gsize($0.count), nil) } != 0
    let closed = gdk_pixbuf_loader_close(loader, nil) != 0
    guard loaded, closed, let source = gdk_pixbuf_loader_get_pixbuf(loader) else {
        throw CommandError(code: "not_an_image", message: "The bytes are not an image GdkPixbuf can read.")
    }
    let (width, height) = (Int(gdk_pixbuf_get_width(source)), Int(gdk_pixbuf_get_height(source)))
    let scale = min(1, Double(maxSize) / Double(max(width, height)))
    let (newWidth, newHeight) = (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
    guard let scaled = gdk_pixbuf_scale_simple(source, Int32(newWidth), Int32(newHeight), GDK_INTERP_BILINEAR) else {
        throw CommandError(code: "not_an_image", message: "Couldn't scale the image.")
    }
    defer { g_object_unref(UnsafeMutableRawPointer(scaled)) }
    let channels = Int(gdk_pixbuf_get_n_channels(scaled)), stride = Int(gdk_pixbuf_get_rowstride(scaled))
    let pixels = gdk_pixbuf_get_pixels(scaled)!
    for y in 0..<newHeight {
        for x in 0..<newWidth {
            let p = pixels + y * stride + x * channels
            let gray = UInt8((299 * Int(p[0]) + 587 * Int(p[1]) + 114 * Int(p[2])) / 1000)
            p[0] = gray; p[1] = gray; p[2] = gray
        }
    }
    var buffer: UnsafeMutablePointer<gchar>?
    var size: gsize = 0
    let type = strdup("png")
    defer { free(type) }
    guard gdk_pixbuf_save_to_bufferv(scaled, &buffer, &size, type, nil, nil, nil) != 0, let buffer else {
        throw CommandError(code: "encoding_failed", message: "Couldn't encode the PNG.")
    }
    defer { g_free(buffer) }
    return BinaryPayload(Data(bytes: buffer, count: Int(size)), contentType: "image/png")
}
#else
func grayscalePNG(_ data: Data, maxSize: Int) throws -> BinaryPayload {
    throw CommandError(code: "unsupported", message: "No image library on this platform.")
}
#endif
