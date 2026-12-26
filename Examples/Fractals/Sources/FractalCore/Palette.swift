/// Colors from the edge of the set outwards; they repeat.
public enum Palette: String, Codable, CaseIterable, Sendable {
    case ocean = "Ocean"
    case fire = "Fire"
    case gray = "Gray"

    private var stops: [(red: Double, green: Double, blue: Double)] {
        switch self {
        case .ocean: [(0, 7, 100), (32, 107, 203), (237, 255, 255), (255, 170, 0), (60, 20, 10)]
        case .fire: [(20, 0, 10), (150, 10, 20), (245, 110, 10), (255, 235, 130), (110, 30, 50)]
        case .gray: [(20, 20, 24), (235, 235, 240)]
        }
    }

    static let tableSize = 1024

    /// RGBA pixels (R in the lowest byte), blended between the stops and back to the first one.
    func table() -> [UInt32] {
        let stops = stops
        return (0..<Self.tableSize).map { index in
            let position = Double(index) / Double(Self.tableSize) * Double(stops.count)
            let first = stops[Int(position)]
            let second = stops[(Int(position) + 1) % stops.count]
            let fraction = position - position.rounded(.down)
            func blend(_ a: Double, _ b: Double) -> UInt32 { UInt32(a + (b - a) * fraction) }
            return blend(first.red, second.red) | blend(first.green, second.green) << 8
                | blend(first.blue, second.blue) << 16 | 0xFF00_0000
        }
    }
}
