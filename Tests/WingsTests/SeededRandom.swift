import Foundation

/// SplitMix64: tiny, fast and identical on every platform, so a seed always gives the same cases.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }

    mutating func double() -> Double {
        // Finite values only: JSON has no NaN/Infinity.
        let values: [Double] = [0, -0.0, 1, -1, 0.1, 1e21, -1e-7, Double(Int32.max), 9_007_199_254_740_992]
        return int(in: 0...3) == 0 ? values[int(in: 0...(values.count - 1))] : Double(Int64(bitPattern: next())) / 1e6
    }

    /// Strings built from pieces that broke escaping somewhere before, plus random scalars.
    mutating func nastyString() -> String {
        var result = ""
        for _ in 0..<int(in: 0...12) {
            switch int(in: 0...3) {
            case 0, 1:
                result += Self.pieces[int(in: 0...(Self.pieces.count - 1))]
            case 2:
                result.unicodeScalars.append(randomScalar())
            default:
                result += String(UnicodeScalar(UInt8(int(in: 0x20...0x7E))))
            }
        }
        return result
    }

    private mutating func randomScalar() -> UnicodeScalar {
        while true {
            let value: UInt32 = switch int(in: 0...3) {
            case 0: UInt32(int(in: 0...0x1F))          // control characters incl. NUL
            case 1: UInt32(int(in: 0x80...0x7FF))
            case 2: UInt32(int(in: 0x800...0xFFFF))    // BMP (surrogates skipped below)
            default: UInt32(int(in: 0x10000...0x10FFFF))
            }
            if let scalar = UnicodeScalar(value) { return scalar }
        }
    }

    static let pieces = [
        "\"", "'", "`", "\\", "\\\\", "\\u0000", "\\n", "${", "${x}", "\u{2028}", "\u{2029}", "\u{0}",
        "</script>", "<!--", "-->", "<script>", "]]>", "\r\n", "\t", "\u{FEFF}", "\u{200B}", "\u{7F}",
        "🪽", "👩🏽‍💻", "🇩🇪", "e\u{301}", "é", "\u{10FFFF}", "\u{FFFD}", "{\"ok\":true}", "\"});alert(1);//",
        "'); alert(1); //", "*/", "/*", "null", "undefined", "__proto__", "constructor",
    ]
}
