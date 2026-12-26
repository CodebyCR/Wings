#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(WASILibc)
import WASILibc
#elseif canImport(ucrt)
import ucrt
#endif

/// Computes a picture row by row, so the page can show rows as they are done and the host can split them
/// between cores.
public struct FractalRenderer: Sendable {
    public let request: FractalRequest
    private let colors: [UInt32]

    public init(_ request: FractalRequest) {
        self.request = request
        colors = request.palette.table()
    }

    /// Writes `rows` of the picture into `pixels` (`rows.count × width` RGBA pixels).
    public func render(rows: Range<Int>, into pixels: UnsafeMutableBufferPointer<UInt32>) {
        let width = request.width
        precondition(pixels.count >= rows.count * width)
        let region = request.region
        let step = region.span / Double(request.height)
        let left = region.center.x - step * (Double(width) - 1) / 2
        let top = region.center.y + step * (Double(request.height) - 1) / 2

        colors.withUnsafeBufferPointer { colors in
            var index = 0
            for row in rows {
                let y = top - Double(row) * step
                for column in 0..<width {
                    let x = left + Double(column) * step
                    let steps = if let c = region.julia {
                        escapeSteps(x, y, c.x, c.y)
                    } else if Self.isInsideMainBulbs(x, y) {
                        Self.inside
                    } else {
                        escapeSteps(0, 0, x, y)
                    }
                    pixels[index] = steps < 0 ? 0xFF00_0000 : colors[Int(steps * 24) % Palette.tableSize]
                    index &+= 1
                }
            }
        }
    }

    private static let inside = -1.0

    /// Steps of z = z² + c until z is far away, with a fraction for smooth colors; `inside` if it stays.
    @inline(__always)
    private func escapeSteps(_ startX: Double, _ startY: Double, _ cx: Double, _ cy: Double) -> Double {
        var x = startX, y = startY
        var xx = x * x, yy = y * y
        var step = 0
        while xx + yy <= 65536 {
            if step == request.iterations { return Self.inside }
            y = 2 * x * y + cy
            x = xx - yy + cx
            xx = x * x
            yy = y * y
            step &+= 1
        }
        return max(0, Double(step) + 4 - log2(log2(xx + yy)))
    }

    /// The two largest parts of the Mandelbrot set never escape and have a formula: no need to iterate.
    @inline(__always)
    private static func isInsideMainBulbs(_ x: Double, _ y: Double) -> Bool {
        let yy = y * y
        let q = (x - 0.25) * (x - 0.25) + yy
        return q * (q + (x - 0.25)) <= 0.25 * yy || (x + 1) * (x + 1) + yy <= 0.0625
    }
}
