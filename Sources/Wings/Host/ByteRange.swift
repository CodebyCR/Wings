//
//  ByteRange.swift
//  Wings
//
//  The `Range` request header (RFC 9110, 14.2) for files of the `wings://app` scheme.
//

import Foundation

enum ByteRange: Equatable {
    /// Answer with the whole file (200): also for anything we don't support, as the RFC allows –
    /// other units, several ranges, malformed values.
    case whole
    /// Answer with these bytes (206); never empty.
    case part(Range<UInt64>)
    /// The range starts behind the end of the file (416).
    case unsatisfiable

    /// Reads `bytes=first-last`, `bytes=first-` or `bytes=-suffixLength` for a file of `size` bytes.
    static func parse(_ header: String, size: UInt64) -> ByteRange {
        let halves = header.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard halves.count == 2, halves[0].trimmingCharacters(in: .whitespaces).lowercased() == "bytes" else { return .whole }
        let bounds = halves[1].trimmingCharacters(in: .whitespaces)
            .split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard bounds.count == 2, bounds.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return .whole }

        if bounds[0].isEmpty {
            guard let length = UInt64(bounds[1]) else { return .whole }
            guard length > 0, size > 0 else { return .unsatisfiable }
            return .part(size - min(length, size)..<size)
        }
        guard let first = UInt64(bounds[0]) else { return .whole }
        var last = UInt64.max
        if !bounds[1].isEmpty {
            guard let value = UInt64(bounds[1]), value >= first else { return .whole }
            last = value
        }
        guard first < size else { return .unsatisfiable }
        return .part(first..<min(last, size - 1) + 1)
    }
}
