/// What the page asks the host for: a picture, on one core or on all of them.
public struct NativeRequest: Codable, Sendable {
    /// Name of the host's binary command; it answers with width × height RGBA pixels.
    public static let command = "renderFractal"

    public var picture: FractalRequest
    public var allCores: Bool

    public init(picture: FractalRequest, allCores: Bool) {
        self.picture = picture
        self.allCores = allCores
    }
}

/// One picture: what to compute and how large.
public struct FractalRequest: Codable, Sendable, Equatable {
    public var region: Region
    /// Steps after which a point counts as inside.
    public var iterations: Int
    public var palette: Palette
    public var width: Int
    public var height: Int

    public init(region: Region, iterations: Int, palette: Palette, width: Int, height: Int) {
        self.region = region
        self.iterations = iterations
        self.palette = palette
        self.width = width
        self.height = height
    }

    /// Limits for what the host computes on request.
    public var isValid: Bool {
        (1...8192).contains(width) && (1...8192).contains(height) && (1...20_000).contains(iterations)
            && region.span.isFinite && region.span > 0 && region.center.x.isFinite && region.center.y.isFinite
    }

    /// The same picture with fewer pixels.
    public func reduced(by factor: Int) -> FractalRequest {
        var copy = self
        copy.width = max(1, width / factor)
        copy.height = max(1, height / factor)
        return copy
    }
}

public struct Point: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double

    public init(_ x: Double, _ y: Double) {
        self.x = x
        self.y = y
    }
}

/// The visible part of the plane.
public struct Region: Codable, Sendable, Equatable {
    /// Nil shows the Mandelbrot set, a constant shows its Julia set.
    public var julia: Point?
    public var center: Point
    /// Height of the visible part; the width follows from the picture's shape.
    public var span: Double

    public init(julia: Point? = nil, center: Point, span: Double) {
        self.julia = julia
        self.center = center
        self.span = span
    }

    /// Below this, neighboring pixels are the same `Double`.
    public static let smallestSpan = 1e-12
    public static let largestSpan = 8.0

    /// Zooms so that the point under the pointer stays there. `x` and `y` run from 0 to 1 across the picture.
    public mutating func zoom(by factor: Double, x: Double = 0.5, y: Double = 0.5, aspectRatio: Double = 1) {
        let newSpan = min(max(span * factor, Self.smallestSpan), Self.largestSpan)
        center.x += (x - 0.5) * (span - newSpan) * aspectRatio
        center.y -= (y - 0.5) * (span - newSpan)
        span = newSpan
    }

    /// Moves the picture by a fraction of its height, like dragging it.
    public mutating func drag(x: Double, y: Double) {
        center.x -= x * span
        center.y += y * span
    }
}

/// Views worth a visit.
public enum Place: String, CaseIterable, Sendable {
    case mandelbrot = "Mandelbrot set"
    case seahorses = "Seahorse valley"
    case spiral = "Double spiral"
    case dragon = "Julia: dragon"
    case rabbit = "Julia: rabbit"

    public var region: Region {
        switch self {
        case .mandelbrot: Region(center: Point(-0.65, 0), span: 2.6)
        case .seahorses: Region(center: Point(-0.7453, 0.1127), span: 0.0065)
        case .spiral: Region(center: Point(-0.743643887037151, 0.13182590420533), span: 0.00004)
        case .dragon: Region(julia: Point(-0.8, 0.156), center: Point(0, 0), span: 2.2)
        case .rabbit: Region(julia: Point(-0.123, 0.745), center: Point(0, 0), span: 2.6)
        }
    }

    public var iterations: Int {
        switch self {
        case .mandelbrot, .dragon, .rabbit: 500
        case .seahorses: 1000
        case .spiral: 2500
        }
    }
}
