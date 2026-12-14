import Foundation
import Testing
import CounterShared

/// Names and JSON shapes are the contract between host and frontend.
@Suite struct CounterSharedTests {
    @Test func namesAreStable() {
        #expect(CounterChanged.name == "counterChanged")
        #expect(CounterAPICommands.CounterStatsCommand.name == "counterStats")
        #expect(CounterAPICommands.ResetCounterCommand.name == "resetCounter")
        #expect(CounterReset.name == "counterReset")
    }

    @Test func wireFormat() throws {
        #expect(String(decoding: try JSONEncoder().encode(CounterChanged(count: 3)), as: UTF8.self) == #"{"count":3}"#)
        #expect(String(decoding: try JSONEncoder().encode(CounterAPICommands.CounterStatsCommand()), as: UTF8.self) == "{}")
        let stats = try JSONDecoder().decode(CounterStats.self, from: Data(#"{"lastCount":3,"changes":5}"#.utf8))
        #expect(stats == CounterStats(lastCount: 3, changes: 5))
    }
}
