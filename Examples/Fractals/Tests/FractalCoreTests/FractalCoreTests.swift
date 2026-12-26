import Testing
import FractalCore

@Suite struct FractalCoreTests {
    static let black: UInt32 = 0xFF00_0000

    func render(_ region: Region, width: Int = 61, height: Int = 41, rows: Range<Int>? = nil) -> [UInt32] {
        let request = FractalRequest(region: region, iterations: 300, palette: .ocean, width: width, height: height)
        let rows = rows ?? 0..<height
        var pixels = [UInt32](repeating: 0, count: rows.count * width)
        pixels.withUnsafeMutableBufferPointer { FractalRenderer(request).render(rows: rows, into: $0) }
        return pixels
    }

    @Test func knowsInsideFromOutside() {
        // One pixel each: 0, -1 and i never escape; 1 and -2.1 do.
        for (point, isInside) in [(Point(0, 0), true), (Point(-1, 0), true), (Point(0, 1), true), (Point(1, 0), false), (Point(-2.1, 0), false)] {
            let pixel = render(Region(center: point, span: 1e-9), width: 1, height: 1)[0]
            #expect((pixel == Self.black) == isInside, "\(point)")
        }
    }

    @Test func pictureIsSymmetricAndOpaque() {
        let pixels = render(Place.mandelbrot.region)
        for row in 0..<41 {
            for column in 0..<61 { #expect(pixels[row * 61 + column] == pixels[(40 - row) * 61 + column]) }
        }
        #expect(pixels.allSatisfy { $0 >> 24 == 0xFF })
        #expect(Set(pixels).count > 20)
    }

    @Test(arguments: Place.allCases) func bandsMakeTheWholePicture(place: Place) {
        let whole = render(place.region)
        #expect(render(place.region, rows: 0..<13) + render(place.region, rows: 13..<41) == whole)
    }

    @Test func zoomKeepsThePointUnderThePointer() {
        var region = Region(center: Point(1, 2), span: 4)
        let aspectRatio = 1.5
        func under(_ x: Double, _ y: Double) -> Point {
            Point(region.center.x + (x - 0.5) * region.span * aspectRatio, region.center.y - (y - 0.5) * region.span)
        }
        let before = under(0.25, 0.9)
        region.zoom(by: 0.5, x: 0.25, y: 0.9, aspectRatio: aspectRatio)
        #expect(region.span == 2)
        #expect(under(0.25, 0.9) == before)
        region.zoom(by: 0)
        #expect(region.span == Region.smallestSpan)
    }

    @Test func refusesUnreasonablePictures() {
        let good = FractalRequest(region: Place.mandelbrot.region, iterations: 100, palette: .fire, width: 10, height: 10)
        #expect(good.isValid)
        for change in [\FractalRequest.width, \.height, \.iterations] {
            for value in [0, -1, 1_000_000] {
                var bad = good
                bad[keyPath: change] = value
                #expect(!bad.isValid)
            }
        }
        var bad = good
        bad.region.span = .nan
        #expect(!bad.isValid)
    }
}
