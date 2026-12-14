//
//  AppleFrameworkCommands.swift
//  WingsDemo
//
//  Binary commands built on Apple frameworks (CryptoKit, ImageIO). Elsewhere they aren't registered
//  yet; the Linux host (#17) decides on replacements.
//

import Foundation
import Wings

#if canImport(CryptoKit) && canImport(ImageIO)
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
func registerAppleFrameworkCommands(on app: WingsApp) {
    app.commands.registerBinary("sha256") { (body: BinaryPayload) in
        BinaryPayload(Data(SHA256.hash(data: body.data)), contentType: "application/octet-stream")
    }
    app.commands.registerBinary("grayscale") { (arguments: ImageArguments, body: BinaryPayload) in
        try grayscalePNG(body.data, maxSize: arguments.maxSize ?? 512)
    }
}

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
#else
@MainActor
func registerAppleFrameworkCommands(on app: WingsApp) {}
#endif
