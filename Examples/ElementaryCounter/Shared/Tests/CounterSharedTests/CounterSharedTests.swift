import Foundation
import Testing
import CounterShared

/// The JSON shape is the contract with the frontend's JavaScript conversion (CounterShared+JS.swift).
@Suite struct CounterSharedTests {
    @Test func wireFormat() throws {
        let changed = String(decoding: try JSONEncoder().encode(CounterChanged(count: 3)), as: UTF8.self)
        #expect(changed == #"{"count":3}"#)
        let stats = try JSONDecoder().decode(CounterStats.self, from: Data(#"{"lastCount":3,"changes":5}"#.utf8))
        #expect(stats == CounterStats(lastCount: 3, changes: 5))
        #expect(CounterChanged.event == "counterChanged")
        #expect(CounterStats.command == "counterStats")
    }
}
